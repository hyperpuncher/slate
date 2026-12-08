package slate

import clay "../vendor/clay"
import "core:c"
import "core:dynlib"
import "core:fmt"
import "core:math"
import "core:os"
import "core:strings"
import sdl "vendor:sdl3"
import img "vendor:sdl3/image"

@(rodata)
SYSTEM_ICON_SVGS := [System_Action]string {
	.Reboot    = #load("../vendor/lucide/rotate-cw.svg"),
	.Power_Off = #load("../vendor/lucide/power.svg"),
}

@(private = "file")
ROUNDED_SEGMENTS :: 12
@(private = "file")
ROUNDED_POINTS :: 4 * (ROUNDED_SEGMENTS + 1)

@(private = "file")
rounded_unit_dirs: [ROUNDED_POINTS][2]f32
@(private = "file")
rounded_rect_indices: [ROUNDED_POINTS * 9]c.int
@(private = "file")
rounded_border_indices: [ROUNDED_POINTS * 18]c.int

@(init, private = "file")
init_rounded_tables :: proc "contextless" () {
	for corner in 0 ..< 4 {
		for step in 0 ..= ROUNDED_SEGMENTS {
			angle := (f32(corner + 2) + f32(step) / ROUNDED_SEGMENTS) * (math.PI * 0.5)
			idx := corner * (ROUNDED_SEGMENTS + 1) + step
			rounded_unit_dirs[idx] = {math.cos(angle), math.sin(angle)}

			next := (idx + 1) % ROUNDED_POINTS
			a := c.int(idx + 1)
			b := c.int(next + 1)
			oa, ob := a + ROUNDED_POINTS, b + ROUNDED_POINTS
			tri := [9]c.int{0, a, b, a, oa, ob, a, ob, b}
			copy(rounded_rect_indices[idx * 9:][:9], tri[:])

			base := idx * 18
			for strip in 0 ..< 3 {
				a0 := c.int(idx * 4 + strip)
				b0 := c.int(idx * 4 + strip + 1)
				a1 := c.int(next * 4 + strip)
				b1 := c.int(next * 4 + strip + 1)
				quad := [6]c.int{a0, a1, b0, b0, a1, b1}
				copy(rounded_border_indices[base + strip * 6:][:6], quad[:])
			}
		}
	}
}

Clip_Stack :: struct {
	rects: [16]sdl.Rect,
	depth: int,
}

clip_push :: proc(cs: ^Clip_Stack, renderer: ^sdl.Renderer, rect: sdl.Rect) {
	clipped := rect
	if cs.depth > 0 {
		parent := cs.rects[cs.depth - 1]
		x0 := max(parent.x, rect.x)
		y0 := max(parent.y, rect.y)
		x1 := min(parent.x + parent.w, rect.x + rect.w)
		y1 := min(parent.y + parent.h, rect.y + rect.h)
		clipped = sdl.Rect {
			x = x0,
			y = y0,
			w = max(x1 - x0, 0),
			h = max(y1 - y0, 0),
		}
	}
	if cs.depth < len(cs.rects) {
		cs.rects[cs.depth] = clipped
		cs.depth += 1
	}
	sdl.SetRenderClipRect(renderer, &clipped)
}

clip_pop :: proc(cs: ^Clip_Stack, renderer: ^sdl.Renderer) {
	if cs.depth > 0 {
		cs.depth -= 1
	}
	if cs.depth > 0 {
		parent := cs.rects[cs.depth - 1]
		sdl.SetRenderClipRect(renderer, &parent)
	} else {
		sdl.SetRenderClipRect(renderer, nil)
	}
}

upload_surface :: proc(renderer: ^sdl.Renderer, surface: ^sdl.Surface) -> ^sdl.Texture {
	if surface == nil {
		return nil
	}
	tex := sdl.CreateTextureFromSurface(renderer, surface)
	if tex == nil {
		return nil
	}
	sdl.SetTextureBlendMode(tex, sdl.BLENDMODE_BLEND)
	sdl.SetTextureScaleMode(tex, .LINEAR)
	return tex
}

destroy_textures :: proc(textures: ^$T) {
	for &tex in textures {
		if tex != nil {
			sdl.DestroyTexture(tex)
			tex = nil
		}
	}
}

@(private = "file")
CAIRO_FORMAT_ARGB32 :: c.int(0)

@(private = "file")
Rsvg_Rectangle :: struct {
	x, y, width, height: f64,
}

@(private = "file")
Rsvg_API :: struct {
	__handle:                            dynlib.Library,
	rsvg_handle_new_from_file:           proc "c" (filename: cstring, err: ^rawptr) -> rawptr,
	rsvg_handle_render_document:         proc "c" (
		handle: rawptr,
		cr: rawptr,
		viewport: ^Rsvg_Rectangle,
		err: ^rawptr,
	) -> c.int,
	g_object_unref:                      proc "c" (obj: rawptr),
	cairo_image_surface_create_for_data: proc "c" (
		data: rawptr,
		format: c.int,
		width, height, stride: c.int,
	) -> rawptr,
	cairo_create:                        proc "c" (target: rawptr) -> rawptr,
	cairo_destroy:                       proc "c" (cr: rawptr),
	cairo_surface_destroy:               proc "c" (surface: rawptr),
}

@(private = "file")
rsvg_api: Rsvg_API
@(private = "file")
rsvg_tried: bool

@(private = "file")
rsvg_ready :: proc() -> bool {
	if !rsvg_tried {
		rsvg_tried = true
		count, _ := dynlib.initialize_symbols(&rsvg_api, "librsvg-2.so.2")
		if count < 7 {
			if rsvg_api.__handle != nil {
				dynlib.unload_library(rsvg_api.__handle)
			}
			rsvg_api = {}
		}
	}
	return rsvg_api.__handle != nil
}

@(private = "file")
unpremultiply_argb32 :: proc(pixels: []u32) {
	for &p in pixels {
		a := p >> 24
		if a == 0 || a == 255 {
			continue
		}
		r := min((((p >> 16) & 0xff) * 255 + a / 2) / a, 255)
		g := min((((p >> 8) & 0xff) * 255 + a / 2) / a, 255)
		b := min(((p & 0xff) * 255 + a / 2) / a, 255)
		p = (a << 24) | (r << 16) | (g << 8) | b
	}
}

@(private = "file")
load_svg_rsvg :: proc(renderer: ^sdl.Renderer, cpath: cstring, px_size: c.int) -> ^sdl.Texture {
	if px_size <= 0 || !rsvg_ready() {
		return nil
	}
	handle := rsvg_api.rsvg_handle_new_from_file(cpath, nil)
	if handle == nil {
		return nil
	}
	defer rsvg_api.g_object_unref(handle)

	stride := px_size * 4
	pixels := make([]u32, int(px_size) * int(px_size), context.temp_allocator)

	surf := rsvg_api.cairo_image_surface_create_for_data(
		raw_data(pixels),
		CAIRO_FORMAT_ARGB32,
		px_size,
		px_size,
		stride,
	)
	if surf == nil {
		return nil
	}
	defer rsvg_api.cairo_surface_destroy(surf)

	cr := rsvg_api.cairo_create(surf)
	if cr == nil {
		return nil
	}
	defer rsvg_api.cairo_destroy(cr)

	vp := Rsvg_Rectangle{0, 0, f64(px_size), f64(px_size)}
	if rsvg_api.rsvg_handle_render_document(handle, cr, &vp, nil) == 0 {
		return nil
	}

	unpremultiply_argb32(pixels)
	sdl_surf := sdl.CreateSurfaceFrom(px_size, px_size, .ARGB8888, raw_data(pixels), stride)
	if sdl_surf == nil {
		return nil
	}
	defer sdl.DestroySurface(sdl_surf)
	return upload_surface(renderer, sdl_surf)
}

@(private = "file")
load_svg_io :: proc(
	renderer: ^sdl.Renderer,
	stream: ^sdl.IOStream,
	px_size: c.int,
) -> ^sdl.Texture {
	if stream == nil {
		return nil
	}
	defer _ = sdl.CloseIO(stream)
	surface := img.LoadSizedSVG_IO(stream, px_size, px_size)
	if surface == nil {
		return nil
	}
	defer sdl.DestroySurface(surface)
	return upload_surface(renderer, surface)
}

load_svg_texture :: proc(
	renderer: ^sdl.Renderer,
	svg_src: string,
	px_size: c.int,
) -> ^sdl.Texture {
	svg, _ := strings.replace_all(svg_src, "currentColor", "#ffffff", context.temp_allocator)
	return load_svg_io(renderer, sdl.IOFromConstMem(raw_data(svg), uint(len(svg))), px_size)
}

load_system_icons :: proc(
	renderer: ^sdl.Renderer,
	icons: ^[System_Action]^sdl.Texture,
	px_size: c.int,
) {
	destroy_textures(icons)
	for kind in System_Action {
		icons[kind] = load_svg_texture(renderer, SYSTEM_ICON_SVGS[kind], px_size)
	}
}

load_icon_file :: proc(renderer: ^sdl.Renderer, path: string, svg_size: c.int) -> ^sdl.Texture {
	if !os.exists(path) {
		return nil
	}
	cpath := strings.clone_to_cstring(path, context.temp_allocator)
	if strings.has_suffix(path, ".svg") {
		if tex := load_svg_rsvg(renderer, cpath, svg_size); tex != nil {
			return tex
		}
		return load_svg_io(renderer, sdl.IOFromFile(cpath, "rb"), svg_size)
	}
	surface := img.Load(cpath)
	if surface == nil {
		return nil
	}
	defer sdl.DestroySurface(surface)
	return upload_surface(renderer, surface)
}

load_app_icon :: proc(
	renderer: ^sdl.Renderer,
	icon_name: string,
	svg_size: c.int,
) -> ^sdl.Texture {
	home := os.get_env("HOME", context.temp_allocator)
	bases := [2]string {
		fmt.tprintf("%s/.local/share/icons/hicolor", home),
		"/usr/share/icons/hicolor",
	}
	sizes := [?]string{"scalable", "1024x1024", "512x512", "256x256", "128x128"}
	for base in bases {
		for sz in sizes {
			ext := sz == "scalable" ? "svg" : "png"
			path := fmt.tprintf("%s/%s/apps/%s.%s", base, sz, icon_name, ext)
			if tex := load_icon_file(renderer, path, svg_size); tex != nil {
				return tex
			}
		}
	}
	for ext in ([2]string{"svg", "png"}) {
		path := fmt.tprintf("/usr/share/pixmaps/%s.%s", icon_name, ext)
		if tex := load_icon_file(renderer, path, svg_size); tex != nil {
			return tex
		}
	}
	return nil
}

load_app_icons :: proc(renderer: ^sdl.Renderer, icons: ^[len(APPS)]^sdl.Texture, svg_size: c.int) {
	destroy_textures(icons)
	for app, i in APPS {
		icons[i] = load_app_icon(renderer, app.icon, svg_size)
	}
}

clay_color_to_fcolor :: proc(col: clay.Color) -> sdl.FColor {
	return {col[0] / 255.0, col[1] / 255.0, col[2] / 255.0, col[3] / 255.0}
}

// Antialiased rounded rectangle (and rounded image) using a 1-pixel alpha fringe.
draw_rounded_rect :: proc(
	renderer: ^sdl.Renderer,
	x, y, w, h: f32,
	radius: f32,
	col: clay.Color,
	texture: ^sdl.Texture = nil,
) {
	if w <= 0 || h <= 0 || col[3] <= 0 {
		return
	}
	r := clamp(radius, 0.0, min(w, h) * 0.5)
	if r < 1.0 && texture == nil {
		sdl.SetRenderDrawColor(renderer, u8(col[0]), u8(col[1]), u8(col[2]), u8(col[3]))
		rect := sdl.FRect{x, y, w, h}
		sdl.RenderFillRect(renderer, &rect)
		return
	}

	verts: [ROUNDED_POINTS * 2 + 1]sdl.Vertex

	tint := clay_color_to_fcolor(col)
	clear := tint
	clear.a = 0

	verts[0] = sdl.Vertex {
		position  = {x + w * 0.5, y + h * 0.5},
		color     = tint,
		tex_coord = {0.5, 0.5},
	}

	corners := [4][2]f32 {
		{x + r, y + r}, // top-left
		{x + w - r, y + r}, // top-right
		{x + w - r, y + h - r}, // bottom-right
		{x + r, y + h - r}, // bottom-left
	}

	r_in := max(0.0, r - 0.5)
	r_out := r + 0.5
	inv_w := 1.0 / w
	inv_h := 1.0 / h

	for corner in 0 ..< 4 {
		cx, cy := corners[corner][0], corners[corner][1]
		for step in 0 ..= ROUNDED_SEGMENTS {
			idx := corner * (ROUNDED_SEGMENTS + 1) + step
			dx, dy := rounded_unit_dirs[idx][0], rounded_unit_dirs[idx][1]

			ix, iy := cx + dx * r_in, cy + dy * r_in
			verts[1 + idx] = sdl.Vertex {
				position  = {ix, iy},
				color     = tint,
				tex_coord = {clamp((ix - x) * inv_w, 0.0, 1.0), clamp((iy - y) * inv_h, 0.0, 1.0)},
			}
			ox, oy := cx + dx * r_out, cy + dy * r_out
			verts[1 + ROUNDED_POINTS + idx] = sdl.Vertex {
				position  = {ox, oy},
				color     = clear,
				tex_coord = {clamp((ox - x) * inv_w, 0.0, 1.0), clamp((oy - y) * inv_h, 0.0, 1.0)},
			}
		}
	}

	sdl.RenderGeometry(
		renderer,
		texture,
		raw_data(verts[:]),
		c.int(len(verts)),
		raw_data(rounded_rect_indices[:]),
		c.int(len(rounded_rect_indices)),
	)
}

// Antialiased rounded border with a 1-pixel alpha fringe on both outer and inner edges.
draw_rounded_border :: proc(
	renderer: ^sdl.Renderer,
	x, y, w, h: f32,
	radius: f32,
	thickness: f32,
	col: clay.Color,
) {
	if w <= 0 || h <= 0 || thickness <= 0 || col[3] <= 0 {
		return
	}
	r_out := clamp(radius, 0.0, min(w, h) * 0.5)
	t := min(thickness, min(w, h) * 0.5)
	r_in := max(r_out - t, 0.0)

	verts: [ROUNDED_POINTS * 4]sdl.Vertex

	tint := clay_color_to_fcolor(col)
	if t < 1.0 {
		tint.a *= t
	}
	clear := tint
	clear.a = 0

	out_corners := [4][2]f32 {
		{x + r_out, y + r_out},
		{x + w - r_out, y + r_out},
		{x + w - r_out, y + h - r_out},
		{x + r_out, y + h - r_out},
	}
	in_corners := [4][2]f32 {
		{x + t + r_in, y + t + r_in},
		{x + w - t - r_in, y + t + r_in},
		{x + w - t - r_in, y + h - t - r_in},
		{x + t + r_in, y + h - t - r_in},
	}

	r0 := r_out + 0.5
	r1 := max(0.0, r_out - 0.5)
	r2 := r_in + 0.5
	r3 := max(0.0, r_in - 0.5)

	for corner in 0 ..< 4 {
		ocx, ocy := out_corners[corner][0], out_corners[corner][1]
		icx, icy := in_corners[corner][0], in_corners[corner][1]
		for step in 0 ..= ROUNDED_SEGMENTS {
			idx := corner * (ROUNDED_SEGMENTS + 1) + step
			dx, dy := rounded_unit_dirs[idx][0], rounded_unit_dirs[idx][1]

			verts[idx * 4 + 0] = sdl.Vertex {
				position = {ocx + dx * r0, ocy + dy * r0},
				color    = clear,
			}
			verts[idx * 4 + 1] = sdl.Vertex {
				position = {ocx + dx * r1, ocy + dy * r1},
				color    = tint,
			}
			verts[idx * 4 + 2] = sdl.Vertex {
				position = {icx + dx * r2, icy + dy * r2},
				color    = tint,
			}
			verts[idx * 4 + 3] = sdl.Vertex {
				position = {icx + dx * r3, icy + dy * r3},
				color    = clear,
			}
		}
	}

	sdl.RenderGeometry(
		renderer,
		nil,
		raw_data(verts[:]),
		c.int(len(verts)),
		raw_data(rounded_border_indices[:]),
		c.int(len(rounded_border_indices)),
	)
}

render_clay_commands :: proc(
	renderer: ^sdl.Renderer,
	tr: ^Text_Renderer,
	commands: ^clay.ClayArray(clay.RenderCommand),
	scale: f32,
) {
	sdl.SetRenderDrawBlendMode(renderer, sdl.BLENDMODE_BLEND)
	clips: Clip_Stack

	for i in 0 ..< commands.length {
		cmd := clay.RenderCommandArray_Get(commands, i)
		bb := cmd.boundingBox
		x := bb.x * scale
		y := bb.y * scale
		w := bb.width * scale
		h := bb.height * scale

		#partial switch cmd.commandType {
		case .Rectangle:
			cfg := cmd.renderData.rectangle
			r := cfg.cornerRadius.topLeft * scale
			draw_rounded_rect(renderer, x, y, w, h, r, cfg.backgroundColor)

		case .Border:
			cfg := cmd.renderData.border
			r := cfg.cornerRadius.topLeft * scale
			thickness := f32(max(cfg.width.top, cfg.width.left)) * scale
			draw_rounded_border(renderer, x, y, w, h, r, thickness, cfg.color)

		case .Text:
			cfg := cmd.renderData.text
			if cfg.stringContents.length <= 0 {
				continue
			}
			str := string(cfg.stringContents.chars[:cfg.stringContents.length])
			px_h := i32(math.round(f32(cfg.fontSize) * scale))
			cached, ok := text_get_or_create(tr, str, px_h)
			if !ok {
				continue
			}
			sdl.SetTextureColorMod(
				cached.texture,
				u8(cfg.textColor[0]),
				u8(cfg.textColor[1]),
				u8(cfg.textColor[2]),
			)
			sdl.SetTextureAlphaMod(cached.texture, u8(cfg.textColor[3]))
			dst := sdl.FRect {
				x = math.round(x),
				y = math.round(y),
				w = f32(cached.width),
				h = f32(cached.height),
			}
			sdl.RenderTexture(renderer, cached.texture, nil, &dst)

		case .Image:
			cfg := cmd.renderData.image
			tex := (^sdl.Texture)(cfg.imageData)
			if tex == nil {
				continue
			}
			tint := clay.Color{255, 255, 255, 255}
			if cmd.userData != nil {
				tint = (^clay.Color)(cmd.userData)^
			}
			r := cfg.cornerRadius.topLeft * scale
			if r >= 1.0 {
				draw_rounded_rect(renderer, x, y, w, h, r, tint, tex)
			} else {
				sdl.SetTextureColorMod(tex, u8(tint[0]), u8(tint[1]), u8(tint[2]))
				sdl.SetTextureAlphaMod(tex, u8(tint[3]))
				rw, rh := math.round(w), math.round(h)
				dst := sdl.FRect {
					x = math.round(x + (w - rw) * 0.5),
					y = math.round(y + (h - rh) * 0.5),
					w = rw,
					h = rh,
				}
				sdl.RenderTexture(renderer, tex, nil, &dst)
			}

		case .ScissorStart:
			x0 := c.int(math.floor(x))
			y0 := c.int(math.floor(y))
			x1 := c.int(math.ceil(x + w))
			y1 := c.int(math.ceil(y + h))
			clip_push(
				&clips,
				renderer,
				sdl.Rect{x = x0, y = y0, w = max(x1 - x0, 0), h = max(y1 - y0, 0)},
			)

		case .ScissorEnd:
			clip_pop(&clips, renderer)
		}
	}
}
