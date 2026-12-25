import Foundation

/// 19d-3a: the part of Aegisub that karaoke templates run on, as Lua source for `KaraokeLuaRuntime`.
///
/// `karaskel` and the templater follow `karaskel-auto4.lua` and `kara-templater.lua` 2.1.7 of Aegisub, and the helpers follow its
/// `util` and `unicode` modules. They work on the lines that Swift hands over instead of a subtitle file, and an error says which
/// template it came from. The notices below and in `THIRD_PARTY_NOTICES.md` belong to them.
///
///     karaskel and kara-templater:
///     Copyright (c) 2007, 2010, Niels Martin Hansen, Rodrigo Braz Monteiro
///     All rights reserved.
///
///     Redistribution and use in source and binary forms, with or without modification, are permitted provided that the
///     following conditions are met:
///
///       * Redistributions of source code must retain the above copyright notice, this list of conditions and the following
///         disclaimer.
///       * Redistributions in binary form must reproduce the above copyright notice, this list of conditions and the following
///         disclaimer in the documentation and/or other materials provided with the distribution.
///       * Neither the name of the Aegisub Group nor the names of its contributors may be used to endorse or promote products
///         derived from this software without specific prior written permission.
///
///     THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES,
///     INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
///     DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
///     SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR
///     SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY,
///     WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF
///     THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
///
///     util:
///     Copyright (c) 2005-2010, Niels Martin Hansen, Rodrigo Braz Monteiro
///     Copyright (c) 2013, Thomas Goyne <plorkyeran@aegisub.org>
///
///     Permission to use, copy, modify, and distribute this software for any purpose with or without fee is hereby granted,
///     provided that the above copyright notice and this permission notice appear in all copies.
///
///     THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES WITH REGARD TO THIS SOFTWARE INCLUDING ALL
///     IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR ANY SPECIAL, DIRECT,
///     INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN
///     ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF OR IN CONNECTION WITH THE USE OR PERFORMANCE OF
///     THIS SOFTWARE.
enum KaraokeLuaScripts {
    struct Chunk {
        /// Lua shows a name that starts with `=` as it is.
        var name: String
        var source: String
    }

    /// In the order they run. The last one applies the templates.
    static let runtime = [Chunk(name: "=aegisub", source: aegisub), Chunk(name: "=karaskel", source: karaskel), Chunk(name: "=templater", source: templater)]

    // MARK: Helpers

    static let aegisub = #"""
    local text_extents, row, log = mls_text_extents, mls_row, mls_log
    mls_text_extents, mls_row, mls_log = nil, nil, nil

    local error, ipairs, pairs, select, tonumber, tostring, type, unpack = error, ipairs, pairs, select, tonumber, tostring, type, unpack
    local floor, abs, sformat = math.floor, math.abs, string.format

    -- utils

    local util = {}

    function util.copy(source)
        local copy = {}
        for k, v in pairs(source) do copy[k] = v end
        return copy
    end

    function util.deep_copy(source)
        local seen = {}
        local function copy(value)
            if type(value) ~= "table" then return value end
            if seen[value] then return seen[value] end
            local result = {}
            seen[value] = result
            for k, v in pairs(value) do result[k] = copy(v) end
            return result
        end
        return copy(source)
    end

    function util.ass_color(r, g, b) return sformat("&H%02X%02X%02X&", b, g, r) end
    function util.ass_alpha(a) return sformat("&H%02X&", a) end
    function util.ass_style_color(r, g, b, a) return sformat("&H%02X%02X%02X%02X", a, b, g, r) end

    function util.extract_color(s)
        -- A style, a color override, an alpha override, or HTML
        local a, b, g, r = s:match("&H(%x%x)(%x%x)(%x%x)(%x%x)")
        if a then return tonumber(r, 16), tonumber(g, 16), tonumber(b, 16), tonumber(a, 16) end
        b, g, r = s:match("&H(%x%x)(%x%x)(%x%x)&")
        if b then return tonumber(r, 16), tonumber(g, 16), tonumber(b, 16), 0 end
        a = s:match("&H(%x%x)&")
        if a then return 0, 0, 0, tonumber(a, 16) end
        r, g, b, a = s:match("#(%x%x)(%x?%x?)(%x?%x?)(%x?%x?)")
        if r then return tonumber(r, 16), tonumber(g, 16) or 0, tonumber(b, 16) or 0, tonumber(a, 16) or 0 end
    end

    function util.alpha_from_style(color)
        local _, _, _, a = util.extract_color(color)
        return util.ass_alpha(a or 0)
    end

    function util.color_from_style(color)
        local r, g, b = util.extract_color(color)
        return util.ass_color(r or 0, g or 0, b or 0)
    end

    function util.clamp(value, min, max)
        if value < min then return min elseif value > max then return max end
        return value
    end

    function util.HSV_to_RGB(H, S, V)
        if S == 0 then
            local grey = util.clamp(V * 255, 0, 255)
            return grey, grey, grey
        end
        H = abs(H) % 360
        local part = floor(H / 60)
        local f = H / 60 - part
        local p, q, t = V * (1 - S), V * (1 - f * S), V * (1 - (1 - f) * S)
        local r, g, b
        if part == 0 then r, g, b = V, t, p
        elseif part == 1 then r, g, b = q, V, p
        elseif part == 2 then r, g, b = p, V, t
        elseif part == 3 then r, g, b = p, q, V
        elseif part == 4 then r, g, b = t, p, V
        else r, g, b = V, p, q end
        return r * 255, g * 255, b * 255
    end

    function util.HSL_to_RGB(H, S, L)
        H, S, L = abs(H) % 360 / 360, util.clamp(S, 0, 1), util.clamp(L, 0, 1)
        local Q = L < 0.5 and L * (1 + S) or L + S - L * S
        local P = 2 * L - Q
        local function component(T)
            if T < 0 then T = T + 1 elseif T > 1 then T = T - 1 end
            if T < 1 / 6 then T = P + (Q - P) * 6 * T
            elseif T < 1 / 2 then T = Q
            elseif T < 2 / 3 then T = P + (Q - P) * (2 / 3 - T) * 6
            else T = P end
            return floor(T * 255 + 0.5)
        end
        return component(H + 1 / 3), component(H), component(H - 1 / 3)
    end

    function util.trim(s) return (s:gsub("^%s*(.-)%s*$", "%1")) end

    function util.headtail(s)
        local a, _, head, tail = s:find("(.-)%s+(.*)")
        if a then return head, tail end
        return s, ""
    end

    function util.words(s)
        return function()
            if s == "" then return end
            local head, tail = util.headtail(s)
            s = tail
            return head
        end
    end

    function util.interpolate(pct, min, max)
        if pct <= 0 then return min elseif pct >= 1 then return max end
        return pct * (max - min) + min
    end

    function util.interpolate_color(pct, first, last)
        local r1, g1, b1 = util.extract_color(first)
        local r2, g2, b2 = util.extract_color(last)
        return util.ass_color(util.interpolate(pct, r1, r2), util.interpolate(pct, g1, g2), util.interpolate(pct, b1, b2))
    end

    function util.interpolate_alpha(pct, first, last)
        local _, _, _, a1 = util.extract_color(first)
        local _, _, _, a2 = util.extract_color(last)
        return util.ass_alpha(util.interpolate(pct, a1, a2))
    end

    table.copy, copy_line, table.copy_deep = util.copy, util.copy, util.deep_copy
    string.headtail, string.trim, string.words = util.headtail, util.trim, util.words
    for _, name in ipairs {
        "ass_color", "ass_alpha", "ass_style_color", "extract_color", "alpha_from_style", "color_from_style", "HSV_to_RGB", "HSL_to_RGB",
        "clamp", "interpolate", "interpolate_color", "interpolate_alpha"
    } do _G[name] = util[name] end

    -- unicode

    unicode = {}

    function unicode.charwidth(s, i)
        local b = s:byte(i or 1)
        if not b or b < 128 then return 1 elseif b < 224 then return 2 elseif b < 240 then return 3 end
        return 4
    end

    function unicode.chars(s)
        local count, i = 0, 1
        return function()
            if i > #s then return end
            local start = i
            count = count + 1
            i = i + unicode.charwidth(s, i)
            return s:sub(start, i - 1), count
        end
    end

    function unicode.len(s)
        local n = 0
        for _ in unicode.chars(s) do n = n + 1 end
        return n
    end

    function unicode.codepoint(s)
        local b = s:byte(1)
        if b < 128 then return b end
        local width = unicode.charwidth(s, 1)
        local result = b - (width == 2 and 192 or width == 3 and 224 or 240)
        for i = 2, width do result = result * 64 + s:byte(i) - 128 end
        return result
    end

    unicode.to_upper_case, unicode.to_lower_case, unicode.to_fold_case = string.upper, string.lower, string.lower

    -- aegisub

    local video = {}

    -- The syllables of a line, as in Aegisub 3: number 0 is always empty, and one without time and text is left out.
    local function parse_karaoke_data(line)
        local text, position = line.text, 1
        local kara, count, time = {[0] = {duration = 0, start_time = 0, end_time = 0, tag = "", text = "", text_stripped = ""}}, 0, 0
        local syl = {duration = 0, tag = "\\k", text = "", text_stripped = ""}
        local function finish()
            count = count + 1
            kara[count] = {
                duration = syl.duration, start_time = time, end_time = time + syl.duration, tag = syl.tag, text = syl.text, text_stripped = syl.text_stripped
            }
            time = time + syl.duration
            syl.text, syl.text_stripped = "", ""
        end
        while position <= #text do
            local open = text:find("{", position, true)
            local close = open and text:find("}", open, true)
            local plain = text:sub(position, close and open - 1 or #text)
            syl.text, syl.text_stripped = syl.text .. plain, syl.text_stripped .. plain
            if not close then break end
            local block = text:sub(open + 1, close - 1)
            position = close + 1
            if not block:find("\\", 1, true) then
                syl.text = syl.text .. "{" .. block .. "}"
            else
                -- Tags with their parentheses, so a \k inside of a \t belongs to it
                local others, start, depth = "", 1, 0
                local function tag(source)
                    -- What follows tells \k from other tags, such as \kt
                    local kind, value, after = source:match("^\\([kK][fo]?)%s*(%-?%d*)(.?)")
                    if not kind or (value == "" and after ~= "") then
                        others = others .. source
                        return
                    end
                    if others ~= "" then syl.text, others = syl.text .. "{" .. others .. "}", "" end
                    if syl.duration > 0 or syl.text_stripped ~= "" then finish() end
                    syl.tag = kind == "K" and "\\kf" or "\\" .. kind
                    syl.duration = (tonumber(value) or 0) * 10
                end
                for i = 1, #block do
                    local c = block:sub(i, i)
                    if c == "(" then depth = depth + 1 elseif c == ")" then depth = depth - 1
                    elseif c == "\\" and depth <= 0 and i > start then
                        tag(block:sub(start, i - 1))
                        start = i
                    end
                end
                tag(block:sub(start))
                if others ~= "" then syl.text = syl.text .. "{" .. others .. "}" end
            end
        end
        finish()
        return kara
    end

    local function out(...)
        local values, n, level, first = {...}, select("#", ...), 0, 1
        if type(values[1]) == "number" and n > 1 then level, first = values[1], 2 end
        if level > 3 then return end
        local message = tostring(values[first])
        if n > first then message = sformat(message, unpack(values, first + 1, n)) end
        log(level, message)
    end

    local function nothing() end
    aegisub = {
        lua_automation_version = 4,
        gettext = function(text) return text end,
        text_extents = function(style, text)
            return text_extents(
                tostring(style.fontname), style.fontsize, style.bold and style.bold ~= 0, style.italic and style.italic ~= 0, style.scale_x, style.scale_y,
                style.spacing, tostring(text)
            )
        end,
        parse_karaoke_data = parse_karaoke_data,
        -- Without a video, Aegisub answers nil too
        video_size = function()
            if video.width then return video.width, video.height, video.width / video.height, 0 end
        end,
        frame_from_ms = function(ms) return video.fps and floor(ms * video.fps / 1000 + 1e-6) or nil end,
        ms_from_frame = function(frame) return video.fps and floor(frame * 1000 / video.fps + 0.5) or nil end,
        keyframes = function() return {} end,
        file_name = function() return "" end,
        log = out,
        debug = {out = out},
        progress = {set = nothing, task = nothing, title = nothing, is_cancelled = function() return false end},
        cancel = function() error("the template asked to stop", 0) end,
        set_undo_point = nothing, register_macro = nothing, register_filter = nothing
    }

    local modules = {["aegisub.util"] = util, ["aegisub.unicode"] = unicode, unicode = unicode, utils = util, ["utils-auto4"] = util}
    function require(name)
        local module = modules[(tostring(name):gsub("%.lua$", ""))]
        if module == nil then error(sformat("%q can't be loaded: templates have karaskel, utils and unicode only", tostring(name)), 2) end
        return module
    end
    include = require

    -- For the two chunks after this one, before any template runs
    mls = {row = row, log = out, video = video, modules = modules}
    """#

    // MARK: karaskel

    static let karaskel = #"""
    local aegisub, unicode = aegisub, unicode
    karaskel = {furigana_scale = 0.5}
    mls.modules["karaskel"], mls.modules["karaskel-auto4"] = karaskel, karaskel

    -- Adds a style for furigana to every style
    function karaskel.add_furigana_styles(styles)
        for i = 1, styles.n do
            local style = styles[i]
            local name = style.name .. "-furigana"
            if not style.name:match("furigana") and not styles[name] then
                local furi = table.copy(style)
                furi.name = name
                furi.fontsize = style.fontsize * karaskel.furigana_scale
                furi.outline = style.outline * karaskel.furigana_scale
                furi.shadow = style.shadow * karaskel.furigana_scale
                styles.n = styles.n + 1
                styles[styles.n], styles[name] = furi, furi
            end
        end
    end

    -- The stripped text, the syllables and the furigana of a line
    function karaskel.preproc_line_text(meta, styles, line)
        local kara = aegisub.parse_karaoke_data(line)
        line.kara = {n = 0}
        line.furi = {n = 0}

        line.text_stripped = ""
        line.duration = line.end_time - line.start_time

        local worksyl = {highlights = {n = 0}, furi = {n = 0}}
        local cur_inline_fx = ""
        for i = 0, #kara do
            local syl = kara[i]

            local inline_fx = syl.text:match("%{.*\\%-([^}\\]+)")
            if inline_fx then cur_inline_fx = inline_fx end

            local prespace, syltext, postspace = syl.text_stripped:match("^([ \t]*)(.-)([ \t]*)$")

            -- A # belongs to the syllable before it. Anything else starts a new one, but never the one at 0.
            local prefix = syltext:sub(1, unicode.charwidth(syltext, 1))
            local isnew = prefix ~= "#" and prefix ~= "＃"
            if isnew and i > 0 then
                line.kara[line.kara.n] = worksyl
                line.kara.n = line.kara.n + 1
                worksyl = {highlights = {n = 0}, furi = {n = 0}}
            end

            local hl = {start_time = syl.start_time, end_time = syl.end_time, duration = syl.duration}
            worksyl.highlights.n = worksyl.highlights.n + 1
            worksyl.highlights[worksyl.highlights.n] = hl

            -- Furigana is kept apart from the syllables. Both kinds of | work.
            if syltext:find("|", 1, true) or syltext:find("｜", 1, true) then
                local maintext, furitext = syltext:gsub("｜", "|"):match("^(.-)|(.-)$")
                syltext = maintext

                -- isbreak: not joined with the furigana before it. spillback: may stick out on the left too.
                local furi = {syl = worksyl, isbreak = false, spillback = false}
                local mark = furitext:sub(1, unicode.charwidth(furitext, 1))
                if mark == "!" or mark == "！" then
                    furi.isbreak = true
                elseif mark == "<" or mark == "＜" then
                    furi.isbreak = true
                    furi.spillback = true
                end
                if furi.isbreak then furitext = furitext:sub(#mark + 1) end

                -- The same fields as a syllable
                furi.start_time, furi.end_time, furi.duration, furi.kdur = syl.start_time, syl.end_time, syl.duration, syl.duration / 10
                furi.text, furi.text_stripped, furi.text_spacestripped = furitext, furitext, furitext
                furi.line, furi.tag, furi.inline_fx, furi.i = line, syl.tag, cur_inline_fx, line.kara.n
                furi.prespace, furi.postspace = "", ""
                furi.highlights = {n = 1, [1] = hl}
                furi.isfuri = true

                line.furi.n = line.furi.n + 1
                line.furi[line.furi.n] = furi
                worksyl.furi.n = worksyl.furi.n + 1
                worksyl.furi[worksyl.furi.n] = furi
            end

            if not worksyl.text or isnew then
                line.text_stripped = line.text_stripped .. prespace .. syltext .. postspace

                worksyl.text, worksyl.tag, worksyl.line = syl.text, syl.tag, line
                worksyl.duration, worksyl.kdur, worksyl.start_time, worksyl.end_time = syl.duration, syl.duration / 10, syl.start_time, syl.end_time

                worksyl.i = line.kara.n
                worksyl.text_stripped = prespace .. syltext .. postspace
                worksyl.inline_fx = cur_inline_fx
                worksyl.text_spacestripped, worksyl.prespace, worksyl.postspace = syltext, prespace, postspace
            else
                worksyl.duration = worksyl.duration + syl.duration
                worksyl.kdur = worksyl.kdur + syl.duration / 10
                worksyl.end_time = syl.end_time
            end
        end

        -- n is the highest number, because the syllable at 0 doesn't count
        line.kara[line.kara.n] = worksyl
    end

    -- The sizes of a line. `text_extents` has corrected them for a layout of another shape already.
    function karaskel.preproc_line_size(meta, styles, line)
        if not line.kara then karaskel.preproc_line_text(meta, styles, line) end

        line.styleref = styles[line.style]
        if not line.styleref then
            aegisub.debug.out(2, "The style %s is missing.", line.style)
            line.styleref = styles[1]
        end

        line.width, line.height, line.descent, line.extlead = aegisub.text_extents(line.styleref, line.text_stripped)
        for s = 0, line.kara.n do
            local syl = line.kara[s]
            syl.style = line.styleref
            syl.width, syl.height = aegisub.text_extents(syl.style, syl.text_spacestripped)
            syl.prespacewidth = aegisub.text_extents(syl.style, syl.prespace)
            syl.postspacewidth = aegisub.text_extents(syl.style, syl.postspace)
        end

        line.furistyle = styles[line.styleref.name .. "-furigana"] or false
        if line.furistyle then
            for f = 1, line.furi.n do
                local furi = line.furi[f]
                furi.style = line.furistyle
                furi.width, furi.height = aegisub.text_extents(furi.style, furi.text)
                furi.prespacewidth, furi.postspacewidth = 0, 0
            end
        end
    end

    function karaskel.preproc_line_pos(meta, styles, line)
        if not line.styleref then karaskel.preproc_line_size(meta, styles, line) end

        -- Before the rest, because furigana may change the width of the line
        if line.furistyle then
            karaskel.do_furigana_layout(meta, styles, line)
        else
            karaskel.do_basic_layout(meta, styles, line)
        end

        local style = line.styleref
        local function margin(name) return line[name] > 0 and line[name] or style[name] end
        line.margin_v = line.margin_t
        line.eff_margin_l, line.eff_margin_r = margin("margin_l"), margin("margin_r")
        line.eff_margin_t, line.eff_margin_b, line.eff_margin_v = margin("margin_t"), margin("margin_b"), margin("margin_v")

        local column = (style.align - 1) % 3
        if column == 0 then
            line.left = line.eff_margin_l
            line.halign = "left"
        elseif column == 1 then
            line.left = (meta.res_x - line.eff_margin_l - line.eff_margin_r - line.width) / 2 + line.eff_margin_l
            line.halign = "center"
        else
            line.left = meta.res_x - line.eff_margin_r - line.width
            line.halign = "right"
        end
        line.center = line.left + line.width / 2
        line.right = line.left + line.width
        line.x = column == 0 and line.left or column == 1 and line.center or line.right
        line.hcenter = line.center

        if style.align <= 3 then
            line.top = meta.res_y - line.eff_margin_b - line.height
            line.valign = "bottom"
        elseif style.align <= 6 then
            line.top = (meta.res_y - line.eff_margin_t - line.eff_margin_b - line.height) / 2 + line.eff_margin_t
            line.valign = "middle"
        else
            line.top = line.eff_margin_t
            line.valign = "top"
        end
        line.middle = line.top + line.height / 2
        line.bottom = line.top + line.height
        line.y = style.align <= 3 and line.bottom or style.align <= 6 and line.middle or line.top
        line.vcenter = line.middle
    end

    function karaskel.do_basic_layout(meta, styles, line)
        local curx = 0
        for i = 0, line.kara.n do
            local syl = line.kara[i]
            syl.left = curx + syl.prespacewidth
            syl.center = syl.left + syl.width / 2
            syl.right = syl.left + syl.width
            curx = curx + syl.prespacewidth + syl.width + syl.postspacewidth
        end
    end

    function karaskel.do_furigana_layout(meta, styles, line)
        -- Neighbors whose furigana joins are one group. A forced break starts a new one.
        local sentinel = {basewidth = 0, furiwidth = 0, syls = {}, furi = {}, spillback = false, left = 0, right = 0}
        local lgroups = {sentinel}
        local last_had_furi = false
        local lg = {basewidth = 0, furiwidth = 0, syls = {}, furi = {}, spillback = false}
        for s = 0, line.kara.n do
            local syl = line.kara[s]
            if (syl.furi.n == 0 or syl.furi[1].isbreak or not last_had_furi) and lg.basewidth > 0 then
                table.insert(lgroups, lg)
                lg = {basewidth = 0, furiwidth = 0, syls = {}, furi = {}, spillback = false}
                last_had_furi = false
            end

            lg.basewidth = lg.basewidth + syl.prespacewidth + syl.width + syl.postspacewidth
            table.insert(lg.syls, syl)
            for f = 1, syl.furi.n do
                local furi = syl.furi[f]
                lg.furiwidth = lg.furiwidth + furi.width
                lg.spillback = lg.spillback or furi.spillback
                table.insert(lg.furi, furi)
                last_had_furi = true
            end
        end
        table.insert(lgroups, lg)
        table.insert(lgroups, sentinel)

        -- The groups
        local curx = 0
        for i = 2, #lgroups - 1 do
            local lg, prev = lgroups[i], lgroups[i - 1]
            if lg.furiwidth == 0 then
                lg.left = curx
                lg.right = lg.left + lg.basewidth
                -- The furigana before it may reach over this group
                if prev.rightspill and prev.rightspill > 0 then
                    lg.leftspill = 0
                    lg.rightspill = prev.rightspill - lg.basewidth
                    prev.rightspill = 0
                end
                curx = curx + lg.basewidth
            else
                -- Furigana never overlaps furigana
                if prev.rightspill and prev.rightspill > 0 then
                    curx = curx + prev.rightspill
                    prev.rightspill = 0
                end
                if lg.furiwidth <= lg.basewidth then
                    lg.left = curx
                    lg.leftspill = (lg.furiwidth - lg.basewidth) / 2
                    lg.rightspill = lg.leftspill
                elseif lg.spillback then
                    lg.leftspill = (lg.furiwidth - lg.basewidth) / 2
                    lg.rightspill = lg.leftspill
                    lg.left = prev.rightspill and curx + lg.leftspill or curx
                else
                    lg.leftspill = 0
                    lg.rightspill = lg.furiwidth - lg.basewidth
                    lg.left = curx
                end
                lg.right = lg.left + lg.basewidth
                curx = lg.right
            end
        end

        -- What is in them
        for _, lg in ipairs(lgroups) do
            local curx = lg.left
            for _, syl in ipairs(lg.syls) do
                syl.left = curx + syl.prespacewidth
                syl.center = syl.left + syl.width / 2
                syl.right = syl.left + syl.width
                curx = syl.right + syl.postspacewidth
            end
            if curx > line.width then line.width = curx end
            if lg.furiwidth < lg.basewidth or lg.spillback then
                curx = lg.left + (lg.basewidth - lg.furiwidth) / 2
            else
                curx = lg.left
            end
            for _, furi in ipairs(lg.furi) do
                furi.left = curx
                furi.center = furi.left + furi.width / 2
                furi.right = furi.left + furi.width
                curx = furi.right
            end
        end
    end

    function karaskel.preproc_line(subs, meta, styles, line) karaskel.preproc_line_pos(meta, styles, line) end
    """#

    // MARK: kara-templater

    static let templater = #"""
    local row, warn, video = mls.row, mls.log, mls.video
    mls = nil

    -- Templates can change every global, so what the templater needs is its own
    local assert, error, getmetatable, ipairs, loadstring, next, pairs, pcall, setfenv, setmetatable, tonumber, tostring, type =
        assert, error, getmetatable, ipairs, loadstring, next, pairs, pcall, setfenv, setmetatable, tonumber, tostring, type
    local floor, format, gmatch, gsub, insert, lower = math.floor, string.format, string.gmatch, string.gsub, table.insert, string.lower
    local copy, headtail, karaskel, chars, text_extents = table.copy, string.headtail, karaskel, unicode.chars, aegisub.text_extents

    local function round(value) return floor(value + 0.5) end

    local function fail(what, err, source)
        if #source > 240 then source = source:sub(1, 240) .. "…" end
        error(format("%s: %s\nIn: %s", what, tostring(err), source), 0)
    end

    -- Templates

    local template_modifiers = {
        ["pre-line"] = true, line = true, syl = true, furi = true, char = true, all = true, ["repeat"] = true, loop = true, notext = true,
        keeptags = true, noblank = true, multi = true, fx = true, fxgroup = true
    }

    -- The number after `loop`, and what follows it
    local function read_loops(rest, line)
        local times, tail = headtail(rest)
        local loops = tonumber(times)
        if loops then return loops, tail end
        warn(3, "%q is no number of loops: %s", times, line.effect)
        return 1, rest
    end

    local function parse_code(line, templates, rest)
        local template = {code = line.text, loops = 1, style = line.style}
        local inserted = false
        while rest ~= "" do
            local m
            m, rest = headtail(rest)
            m = lower(m)
            if m == "once" or m == "line" or m == "syl" or m == "furi" then
                insert(templates[m], template)
                inserted = true
            elseif m == "all" then
                template.style = nil
            elseif m == "noblank" then
                template.noblank = true
            elseif m == "repeat" or m == "loop" then
                template.loops, rest = read_loops(rest, line)
            elseif m ~= "" then
                warn(3, "Code lines have no modifier %q: %s", m, line.effect)
            end
        end
        if not inserted then insert(templates.once, template) end
    end

    local function parse_template(line, templates, rest)
        local template = {
            t = "", pre = "", style = line.style, loops = 1, layer = line.layer, addtext = true, keeptags = false, multi = false, isline = false,
            perchar = false, noblank = false
        }
        local inserted = false
        while rest ~= "" do
            local m
            m, rest = headtail(rest)
            m = lower(m)
            if (m == "pre-line" or m == "line") and not inserted then
                -- Lines with the same name are one template
                local id, tail = headtail(rest)
                id = lower(id)
                if id == "" or template_modifiers[id] then id = nil else rest = tail end
                if id and templates.line[id] then
                    template = templates.line[id]
                elseif id then
                    template.id = id
                    templates.line[id] = template
                else
                    insert(templates.line, template)
                end
                inserted = true
                template.isline = true
                if m == "line" then template.t = template.t .. line.text else template.pre = template.pre .. line.text end
            elseif (m == "syl" or m == "furi") and not template.isline then
                insert(templates[m], template)
                inserted = true
            elseif m == "pre-line" or m == "line" or m == "syl" or m == "furi" then
                warn(2, "%q can't be combined with the class before it: %s", m, line.effect)
            elseif m == "all" then
                template.style = nil
            elseif m == "repeat" or m == "loop" then
                template.loops, rest = read_loops(rest, line)
            elseif m == "notext" then
                template.addtext = false
            elseif m == "keeptags" then
                template.keeptags = true
            elseif m == "multi" then
                template.multi = true
            elseif m == "char" then
                template.perchar = true
            elseif m == "noblank" then
                template.noblank = true
            elseif m == "fx" or m == "fxgroup" then
                local name, tail = headtail(rest)
                if name ~= "" then
                    template[m], rest = name, tail
                else
                    warn(3, "%s needs a name: %s", m, line.effect)
                end
            elseif m ~= "" then
                warn(3, "Templates have no modifier %q: %s", m, line.effect)
            end
        end
        if not inserted then insert(templates.syl, template) end
        if not template.isline then template.t = line.text end
    end

    local function matching_templates(templates, line, tenv)
        local key = nil
        return function()
            while true do
                local t
                key, t = next(templates, key)
                if not t then return nil end
                if (t.style == line.style or not t.style) and (not t.fxgroup or tenv.fxgroup[t.fxgroup] ~= false) then return t end
            end
        end
    end

    -- tenv.j and tenv.maxj control the loop, so a template can change them
    local function template_loop(tenv, loops)
        tenv.maxj = loops
        tenv.j = 0
        return function()
            if tenv.j >= tenv.maxj then return nil end
            tenv.j = tenv.j + 1
            return tenv.j, tenv.maxj
        end
    end

    local function run_code_template(template, tenv)
        if not template.run then
            local run, err = loadstring(template.code, "=code")
            if not run then fail("A code line can't be read", err, template.code) end
            template.run = setfenv(run, tenv)
        end
        for _ in template_loop(tenv, template.loops) do
            local done, err = pcall(template.run)
            if not done then fail("A code line failed", err, template.code) end
        end
    end

    local function run_text_template(template, tenv, varctx)
        local text = gsub(template, "$([%a_]+)", function(name)
            name = lower(name)
            local value = varctx[name]
            if value ~= nil then return value end
            warn(2, "Templates have no variable $%s: %s", name, template)
            return "$" .. name
        end)
        return (gsub(text, "!(.-)!", function(expression)
            local run, err = loadstring("return (" .. expression .. ")", "=expression")
            if not run then fail("An expression can't be read", err, template) end
            local done, value = pcall(setfenv(run, tenv))
            if not done then fail("An expression failed", value, template) end
            if value and type(value) ~= "string" and type(value) ~= "number" then fail("An expression gives a " .. type(value), expression, template) end
            return value
        end))
    end

    -- Applying them

    local function append(line)
        line.effect = "fx"
        row(line.layer, line.start_time, line.end_time, line.style, line.actor, line.margin_l, line.margin_r, line.margin_t, line.effect, line.text)
    end

    local function set_ctx_syl(varctx, line, syl)
        varctx.sstart, varctx.send, varctx.sdur = syl.start_time, syl.end_time, syl.duration
        varctx.skdur = syl.duration / 10
        varctx.smid = syl.start_time + syl.duration / 2
        varctx["start"], varctx["end"], varctx.dur, varctx.kdur, varctx.mid = varctx.sstart, varctx.send, varctx.sdur, varctx.skdur, varctx.smid
        varctx.si, varctx.i = syl.i, syl.i
        varctx.sleft, varctx.scenter, varctx.sright = round(line.left + syl.left), round(line.left + syl.center), round(line.left + syl.right)
        varctx.swidth, varctx.sheight = round(syl.width), syl.height
        if syl.isfuri then
            varctx.sbottom = varctx.ltop
            varctx.stop = round(varctx.ltop - syl.height)
            varctx.smiddle = round(varctx.ltop - syl.height / 2)
        else
            varctx.stop, varctx.smiddle, varctx.sbottom = varctx.ltop, varctx.lmiddle, varctx.lbottom
        end
        varctx.sx = line.halign == "left" and varctx.sleft or line.halign == "center" and varctx.scenter or varctx.sright
        varctx.sy = line.valign == "top" and varctx.stop or line.valign == "middle" and varctx.smiddle or varctx.sbottom
        for _, name in ipairs {"left", "center", "right", "width", "middle", "bottom", "height", "x", "y"} do varctx[name] = varctx["s" .. name] end
        varctx.top = varctx.stop
    end

    local function is_syl_blank(syl)
        if syl.duration <= 0 then return true end
        return #gsub(gsub(syl.text_stripped, "[ \t\n\r]", ""), "　", "") <= 0
    end

    local function apply_one_syllable_template(syl, line, t, tenv, varctx, skip_perchar, skip_multi)
        if t.fx and t.fx ~= syl.inline_fx then return false end
        if t.noblank and is_syl_blank(syl) then return false end
        local applied = false

        if not skip_perchar and t.perchar then
            local charsyl = copy(syl)
            tenv.syl = charsyl
            local left = syl.left
            for c in chars(syl.text_stripped) do
                local width = text_extents(syl.style, c)
                charsyl.text, charsyl.text_stripped, charsyl.text_spacestripped = c, c, c
                charsyl.prespace, charsyl.postspace, charsyl.prespacewidth, charsyl.postspacewidth = "", "", 0, 0
                -- As in Aegisub, $width stays the one of the syllable
                charsyl.left, charsyl.center, charsyl.right = left, left + width / 2, left + width
                left = left + width
                set_ctx_syl(varctx, line, charsyl)
                applied = apply_one_syllable_template(charsyl, line, t, tenv, varctx, true, false) or applied
            end
            return applied
        end

        if not skip_multi and t.multi then
            local hlsyl = copy(syl)
            tenv.syl = hlsyl
            for hl = 1, syl.highlights.n do
                local data = syl.highlights[hl]
                hlsyl.start_time, hlsyl.end_time, hlsyl.duration = data.start_time, data.end_time, data.duration
                set_ctx_syl(varctx, line, hlsyl)
                applied = apply_one_syllable_template(hlsyl, line, t, tenv, varctx, true, true) or applied
            end
            return applied
        end

        if t.code then
            tenv.line = line
            run_code_template(t, tenv)
            return false
        end
        for _ in template_loop(tenv, t.loops) do
            local newline = copy(line)
            newline.styleref, newline.style, newline.layer = syl.style, syl.style.name, t.layer
            tenv.line = newline
            newline.text = run_text_template(t.t, tenv, varctx)
            if t.keeptags then
                newline.text = newline.text .. syl.text
            elseif t.addtext then
                newline.text = newline.text .. syl.text_stripped
            end
            append(newline)
            applied = true
        end
        return applied
    end

    local function apply_syllable_templates(syl, line, templates, tenv, varctx)
        local applied = false
        for t in matching_templates(templates, line, tenv) do
            tenv.syl, tenv.basesyl = syl, syl
            set_ctx_syl(varctx, line, syl)
            applied = apply_one_syllable_template(syl, line, t, tenv, varctx, false, false) or applied
        end
        return applied
    end

    local function apply_line(line, templates, tenv)
        local function margin(name) return line[name] > 0 and line[name] or line.styleref[name] end
        local varctx = {
            layer = line.layer, style = line.style, actor = line.actor, syln = line.kara.n, li = line.i,
            lstart = line.start_time, lend = line.end_time, ldur = line.duration, lmid = line.start_time + line.duration / 2,
            margin_l = margin("margin_l"), margin_r = margin("margin_r"), margin_t = margin("margin_t"), margin_b = margin("margin_b"),
            margin_v = margin("margin_t"),
            lleft = round(line.left), lcenter = round(line.left + line.width / 2), lright = round(line.left + line.width), lwidth = round(line.width),
            ltop = round(line.top), lmiddle = round(line.middle), lbottom = round(line.bottom), lheight = round(line.height),
            lx = round(line.x), ly = round(line.y)
        }
        local applied = false

        tenv.orgline = line
        tenv.line, tenv.syl, tenv.basesyl = nil, nil, nil

        for t in matching_templates(templates.line, line, tenv) do
            varctx["start"], varctx["end"], varctx.dur, varctx.mid = varctx.lstart, varctx.lend, varctx.ldur, varctx.lmid
            varctx.kdur = floor(varctx.dur / 10)
            for _, name in ipairs {"left", "center", "right", "width", "top", "middle", "bottom", "height", "x", "y", "i"} do
                varctx[name] = varctx["l" .. name]
            end

            if t.code then
                tenv.line = line
                run_code_template(t, tenv)
            else
                for _ in template_loop(tenv, t.loops) do
                    applied = true
                    local newline = copy(line)
                    tenv.line = newline
                    newline.layer = t.layer
                    newline.text = ""
                    if t.pre ~= "" then newline.text = newline.text .. run_text_template(t.pre, tenv, varctx) end
                    if t.t ~= "" then
                        for i = 1, line.kara.n do
                            local syl = line.kara[i]
                            tenv.syl, tenv.basesyl = syl, syl
                            set_ctx_syl(varctx, line, syl)
                            newline.text = newline.text .. run_text_template(t.t, tenv, varctx)
                            if t.addtext then newline.text = newline.text .. (t.keeptags and syl.text or syl.text_stripped) end
                        end
                    else
                        newline.text = newline.text .. (t.keeptags and line.text or line.text_stripped)
                    end
                    append(newline)
                end
            end
        end

        for i = 0, line.kara.n do applied = apply_syllable_templates(line.kara[i], line, templates.syl, tenv, varctx) or applied end
        if line.furistyle then
            for i = 1, line.furi.n do applied = apply_syllable_templates(line.furi[i], line, templates.furi, tenv, varctx) or applied end
        end
        return applied
    end

    -- What a template can call

    local function environment(meta, styles)
        local tenv = {meta = meta, string = string, math = math, _G = _G, fxgroup = {}}
        tenv.tenv = tenv

        tenv.retime = function(mode, addstart, addend)
            local line, syl = tenv.line, tenv.syl
            local newstart, newend = line.start_time, line.end_time
            addstart, addend = addstart or 0, addend or 0
            if mode == "syl" then
                newstart, newend = line.start_time + syl.start_time + addstart, line.start_time + syl.end_time + addend
            elseif mode == "presyl" then
                newstart, newend = line.start_time + syl.start_time + addstart, line.start_time + syl.start_time + addend
            elseif mode == "postsyl" then
                newstart, newend = line.start_time + syl.end_time + addstart, line.start_time + syl.end_time + addend
            elseif mode == "line" then
                newstart, newend = line.start_time + addstart, line.end_time + addend
            elseif mode == "preline" then
                newstart, newend = line.start_time + addstart, line.start_time + addend
            elseif mode == "postline" then
                newstart, newend = line.end_time + addstart, line.end_time + addend
            elseif mode == "start2syl" then
                newstart, newend = line.start_time + addstart, line.start_time + syl.start_time + addend
            elseif mode == "syl2end" then
                newstart, newend = line.start_time + syl.end_time + addstart, line.end_time + addend
            elseif mode == "set" or mode == "abs" then
                newstart, newend = addstart, addend
            elseif mode == "sylpct" then
                newstart = line.start_time + syl.start_time + addstart * syl.duration / 100
                newend = line.start_time + syl.start_time + addend * syl.duration / 100
            end
            line.start_time, line.end_time, line.duration = newstart, newend, newend - newstart
            return ""
        end

        tenv.relayer = function(layer)
            tenv.line.layer = layer
            return ""
        end
        tenv.restyle = function(style)
            tenv.line.style = style
            tenv.line.styleref = styles[style]
            return ""
        end
        tenv.maxloop = function(loops)
            tenv.maxj = loops
            return ""
        end
        tenv.maxloops = tenv.maxloop
        tenv.loopctl = function(j, loops)
            tenv.j, tenv.maxj = j, loops
            return ""
        end

        local decorators = {}
        local function decorator(owner)
            return function(name) return format("_%s_%s", tostring(tenv[owner]), name) end
        end
        tenv.recall = setmetatable({}, {
            decorators = decorators,
            __call = function(values, name, default)
                if decorators[name] then name = decorators[name](tostring(name)) end
                return values[name] or default
            end
        })
        tenv.remember = function(name, value, decorate)
            decorators[name] = decorate
            if decorate then name = decorate(tostring(name)) end
            tenv.recall[name] = value
            return value
        end
        local of_line, of_syl, of_basesyl = decorator("orgline"), decorator("syl"), decorator("basesyl")
        tenv.remember_line = function(name, value) return tenv.remember(name, value, of_line) end
        tenv.remember_syl = function(name, value) return tenv.remember(name, value, of_syl) end
        tenv.remember_basesyl = function(name, value) return tenv.remember(name, value, of_basesyl) end
        tenv.remember_if = function(name, value, condition, decorate)
            if condition then return tenv.remember(name, value, decorate) end
            return value
        end
        return tenv
    end

    -- The script: records of fields, see `KaraokeLuaRuntime.Input`

    local meta, styles, templates, lines = {res_x = 0, res_y = 0, video_x_correct_factor = 1}, {n = 0}, {once = {}, line = {}, syl = {}, furi = {}}, {}
    for record in gmatch((...), "([^\30]*)\30") do
        local f, n = {}, 0
        for field in gmatch(record .. "\31", "([^\31]*)\31") do
            n = n + 1
            f[n] = field
        end
        if f[1] == "info" then
            meta[lower(f[2])] = f[3]
        elseif f[1] == "resolution" then
            meta.res_x, meta.res_y = tonumber(f[2]), tonumber(f[3])
        elseif f[1] == "video" then
            video.width, video.height, video.fps = tonumber(f[2]), tonumber(f[3]), tonumber(f[4])
        elseif f[1] == "style" then
            local margin_v = tonumber(f[23])
            local style = {
                class = "style", section = "[V4+ Styles]", name = f[2], fontname = f[3], fontsize = tonumber(f[4]),
                color1 = f[5], color2 = f[6], color3 = f[7], color4 = f[8],
                bold = f[9] == "1", italic = f[10] == "1", underline = f[11] == "1", strikeout = f[12] == "1",
                scale_x = tonumber(f[13]), scale_y = tonumber(f[14]), spacing = tonumber(f[15]), angle = tonumber(f[16]), borderstyle = tonumber(f[17]),
                outline = tonumber(f[18]), shadow = tonumber(f[19]), align = tonumber(f[20]), margin_l = tonumber(f[21]), margin_r = tonumber(f[22]),
                margin_t = margin_v, margin_b = margin_v, margin_v = margin_v, encoding = tonumber(f[24]), relative_to = 2
            }
            styles.n = styles.n + 1
            styles[styles.n], styles[style.name] = style, style
        elseif f[1] == "template" or f[1] == "line" then
            local margin_v = tonumber(f[9])
            local line = {
                class = "dialogue", section = "[Events]", comment = f[1] == "template", layer = tonumber(f[2]), start_time = tonumber(f[3]),
                end_time = tonumber(f[4]), style = f[5], actor = f[6], margin_l = tonumber(f[7]), margin_r = tonumber(f[8]), margin_t = margin_v,
                margin_b = margin_v, effect = f[10], text = f[11], extra = {}
            }
            if line.comment then
                local kind, modifiers = headtail(line.effect)
                if lower(kind) == "code" then parse_code(line, templates, modifiers) else parse_template(line, templates, modifiers) end
            else
                insert(lines, line)
            end
        end
    end
    if styles.n == 0 then error("the script has no styles", 0) end
    karaskel.add_furigana_styles(styles)

    local tenv = environment(meta, styles)
    for _, template in ipairs(templates.once) do run_code_template(template, tenv) end
    for i, line in ipairs(lines) do
        line.i = i
        karaskel.preproc_line(nil, meta, styles, line)
        if not apply_line(line, templates, tenv) then warn(2, "No template is for the style %s.", line.style) end
    end
    """#
}
