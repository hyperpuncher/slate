package slate

import clay "../vendor/clay"
import "core:c"
import "core:fmt"
import "core:math"
import "core:strings"
import sdl "vendor:sdl3"
import stbtt "vendor:stb/truetype"

FONT_BYTES :: #load("../assets/fonts/Geist.ttf")
TEXT_CACHE_MAX :: 128

Text_Key :: struct {
	text:      string,
	px_height: i32,
}

Cached_Text :: struct {
	texture: ^sdl.Texture,
	width:   i32,
	height:  i32,
}

Text_Renderer :: struct {
	font:     stbtt.fontinfo,
	renderer: ^sdl.Renderer,
	scale:    f32,
	cache:    map[Text_Key]Cached_Text,
}

text_init :: proc(tr: ^Text_Renderer, renderer: ^sdl.Renderer, scale: f32) -> bool {
	tr.renderer = renderer
	tr.scale = max(scale, 1.0)
	tr.cache = make(map[Text_Key]Cached_Text)
	if !stbtt.InitFont(&tr.font, raw_data(FONT_BYTES), 0) {
		return false
	}
	return true
}

text_destroy :: proc(tr: ^Text_Renderer) {
	text_clear_cache(tr)
	delete(tr.cache)
}

text_clear_cache :: proc(tr: ^Text_Renderer) {
	for k, v in tr.cache {
		if v.texture != nil {
			sdl.DestroyTexture(v.texture)
		}
		delete(k.text)
	}
	clear(&tr.cache)
}

text_set_scale :: proc(tr: ^Text_Renderer, scale: f32) -> bool {
	clamped := max(scale, 1.0)
	if math.abs(tr.scale - clamped) > 0.01 {
		tr.scale = clamped
		text_clear_cache(tr)
		return true
	}
	return false
}

text_measure_px :: proc(tr: ^Text_Renderer, text: string, px_height: f32) -> (w: f32, h: f32) {
	if len(text) == 0 || px_height <= 0 {
		return 0, px_height
	}
	sf := stbtt.ScaleForPixelHeight(&tr.font, px_height)
	ascent, descent, line_gap: c.int
	stbtt.GetFontVMetrics(&tr.font, &ascent, &descent, &line_gap)
	line_h := f32(ascent - descent) * sf

	pen_x: f32 = 0
	prev: rune = 0
	for r in text {
		if prev != 0 {
			pen_x += f32(stbtt.GetCodepointKernAdvance(&tr.font, prev, r)) * sf
		}
		adv, lsb: c.int
		stbtt.GetCodepointHMetrics(&tr.font, r, &adv, &lsb)
		pen_x += f32(adv) * sf
		prev = r
	}
	return math.ceil(pen_x), math.ceil(line_h)
}

clay_measure_text :: proc "c" (
	text: clay.StringSlice,
	config: ^clay.TextElementConfig,
	user_data: rawptr,
) -> clay.Dimensions {
	context = {}
	tr := (^Text_Renderer)(user_data)
	if tr == nil || text.length <= 0 {
		return {0, f32(config.fontSize)}
	}
	s := string(text.chars[:text.length])
	px_h := f32(config.fontSize) * tr.scale
	pw, ph := text_measure_px(tr, s, px_h)
	return {pw / tr.scale, ph / tr.scale}
}

text_get_or_create :: proc(
	tr: ^Text_Renderer,
	text: string,
	px_height: i32,
) -> (
	Cached_Text,
	bool,
) {
	if len(text) == 0 || px_height <= 0 {
		return {}, false
	}
	key := Text_Key {
		text      = text,
		px_height = px_height,
	}
	if cached, ok := tr.cache[key]; ok {
		return cached, true
	}
	if len(tr.cache) >= TEXT_CACHE_MAX {
		text_clear_cache(tr)
	}

	sf := stbtt.ScaleForPixelHeight(&tr.font, f32(px_height))
	ascent, descent, line_gap: c.int
	stbtt.GetFontVMetrics(&tr.font, &ascent, &descent, &line_gap)
	baseline := i32(math.round(f32(ascent) * sf))
	tex_h := max(i32(math.ceil(f32(ascent - descent) * sf)) + 2, 1)

	pw, _ := text_measure_px(tr, text, f32(px_height))
	tex_w := max(i32(math.ceil(pw)) + 2, 1)

	alpha_buf := make([]u8, int(tex_w) * int(tex_h), context.temp_allocator)

	pen_x: f32 = 1.0
	prev: rune = 0
	for r in text {
		if prev != 0 {
			pen_x += f32(stbtt.GetCodepointKernAdvance(&tr.font, prev, r)) * sf
		}
		x0, y0, x1, y1: c.int
		stbtt.GetCodepointBitmapBox(&tr.font, r, sf, sf, &x0, &y0, &x1, &y1)
		gw := x1 - x0
		gh := y1 - y0
		if gw > 0 && gh > 0 {
			glyph_buf := make([]u8, int(gw) * int(gh), context.temp_allocator)
			stbtt.MakeCodepointBitmap(&tr.font, raw_data(glyph_buf), gw, gh, gw, sf, sf, r)
			dst_x0 := i32(math.round(pen_x)) + i32(x0)
			dst_y0 := baseline + i32(y0)
			for gy in 0 ..< gh {
				dy := dst_y0 + i32(gy)
				if dy < 0 || dy >= tex_h {
					continue
				}
				for gx in 0 ..< gw {
					dx := dst_x0 + i32(gx)
					if dx < 0 || dx >= tex_w {
						continue
					}
					src_a := glyph_buf[int(gy) * int(gw) + int(gx)]
					idx := int(dy) * int(tex_w) + int(dx)
					if src_a > alpha_buf[idx] {
						alpha_buf[idx] = src_a
					}
				}
			}
		}
		adv, lsb: c.int
		stbtt.GetCodepointHMetrics(&tr.font, r, &adv, &lsb)
		pen_x += f32(adv) * sf
		prev = r
	}

	rgba := make([]u8, int(tex_w) * int(tex_h) * 4, context.temp_allocator)
	for i in 0 ..< len(alpha_buf) {
		a := alpha_buf[i]
		rgba[i * 4 + 0] = 255
		rgba[i * 4 + 1] = 255
		rgba[i * 4 + 2] = 255
		rgba[i * 4 + 3] = a
	}

	tex := sdl.CreateTexture(tr.renderer, .ABGR8888, .STATIC, c.int(tex_w), c.int(tex_h))
	if tex == nil {
		fmt.eprintln("slate: CreateTexture failed:", sdl.GetError())
		return {}, false
	}
	sdl.SetTextureBlendMode(tex, sdl.BLENDMODE_BLEND)
	sdl.SetTextureScaleMode(tex, .NEAREST)
	sdl.UpdateTexture(tex, nil, raw_data(rgba), c.int(tex_w) * 4)

	entry := Cached_Text {
		texture = tex,
		width   = tex_w,
		height  = tex_h,
	}
	owned_key := Text_Key {
		text      = strings.clone(text),
		px_height = px_height,
	}
	tr.cache[owned_key] = entry
	return entry, true
}
