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
	ascent:   c.int,
	descent:  c.int,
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
	line_gap: c.int
	stbtt.GetFontVMetrics(&tr.font, &tr.ascent, &tr.descent, &line_gap)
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

text_trim_cache :: proc(tr: ^Text_Renderer) {
	if len(tr.cache) >= TEXT_CACHE_MAX {
		text_clear_cache(tr)
	}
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
	line_h := f32(tr.ascent - tr.descent) * sf

	pen_x: f32 = 0
	prev_glyph: c.int = -1
	for r in text {
		glyph := stbtt.FindGlyphIndex(&tr.font, r)
		if prev_glyph >= 0 {
			pen_x += f32(stbtt.GetGlyphKernAdvance(&tr.font, prev_glyph, glyph)) * sf
		}
		adv, lsb: c.int
		stbtt.GetGlyphHMetrics(&tr.font, glyph, &adv, &lsb)
		pen_x += f32(adv) * sf
		prev_glyph = glyph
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
	sf := stbtt.ScaleForPixelHeight(&tr.font, f32(px_height))
	baseline := i32(math.round(f32(tr.ascent) * sf))
	tex_h := max(i32(math.ceil(f32(tr.ascent - tr.descent) * sf)) + 2, 1)

	pw, _ := text_measure_px(tr, text, f32(px_height))
	tex_w := max(i32(math.ceil(pw)) + 2, 1)

	rgba := make([]u8, int(tex_w) * int(tex_h) * 4, context.temp_allocator)
	glyph_buf: []u8

	pen_x: f32 = 1.0
	prev_glyph: c.int = -1
	for r in text {
		glyph := stbtt.FindGlyphIndex(&tr.font, r)
		if prev_glyph >= 0 {
			pen_x += f32(stbtt.GetGlyphKernAdvance(&tr.font, prev_glyph, glyph)) * sf
		}
		x0, y0, x1, y1: c.int
		stbtt.GetGlyphBitmapBox(&tr.font, glyph, sf, sf, &x0, &y0, &x1, &y1)
		gw := x1 - x0
		gh := y1 - y0
		if gw > 0 && gh > 0 {
			need := int(gw) * int(gh)
			if len(glyph_buf) < need {
				glyph_buf = make([]u8, need, context.temp_allocator)
			}
			stbtt.MakeGlyphBitmap(&tr.font, raw_data(glyph_buf), gw, gh, gw, sf, sf, glyph)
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
					base := (int(dy) * int(tex_w) + int(dx)) * 4
					if src_a > rgba[base + 3] {
						rgba[base + 0] = 255
						rgba[base + 1] = 255
						rgba[base + 2] = 255
						rgba[base + 3] = src_a
					}
				}
			}
		}
		adv, lsb: c.int
		stbtt.GetGlyphHMetrics(&tr.font, glyph, &adv, &lsb)
		pen_x += f32(adv) * sf
		prev_glyph = glyph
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
