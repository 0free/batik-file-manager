#!/bin/sh
# Generates the base SVG icon set shipped with batik. Run from the project
# root:
#   sh tools/gen-icons.sh
#
#   icons/ui/   neutral grey chrome icons (transparent background)
#   icons/uiw/  white chrome icons, for use on accent filled surfaces
#   icons/type/ coloured file type icons
#
# Only the icons written below are made. The rest of the set (icons drawn
# by hand, the app mark icons/batik.svg) is left alone, so this script never
# removes a file it does not know.
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
UI="$ROOT/icons/ui"
UIW="$ROOT/icons/uiw"
TYPE="$ROOT/icons/type"
mkdir -p "$UI" "$UIW" "$TYPE"

# UI icons: 24x24, stroked.
ui() {
	cat >"$UI/$1.svg" <<EOF
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="#9aa4b2" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round">
$2
</svg>
EOF
	sed 's/#9aa4b2/#ffffff/g' "$UI/$1.svg" >"$UIW/$1.svg"
}

# File icons: 24x24, filled shapes carrying their own colour.
ficon() {
	cat >"$TYPE/$1.svg" <<EOF
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24">
$2
</svg>
EOF
}

ui back '<path d="M15 5 8 12l7 7"/>'
ui forward '<path d="M9 5l7 7-7 7"/>'
ui up '<path d="M5 15l7-7 7 7"/>'
ui down '<path d="M5 9l7 7 7-7"/>'
ui refresh '<path d="M20 12a8 8 0 1 1-2.6-5.9"/><path d="M20 4v4h-4"/>'
ui home '<path d="M4 11l8-7 8 7"/><path d="M6 10v10h4v-6h4v6h4V10"/>'
ui search '<circle cx="11" cy="11" r="6"/><path d="M16 16l4 4"/>'
ui replace '<path d="M4 8h13"/><path d="M14 5l3 3-3 3"/><path d="M20 16H7"/><path d="M10 13l-3 3 3 3"/>'
ui settings '<path d="M4 7h10M18 7h2M4 17h2M10 17h10"/><circle cx="16" cy="7" r="2"/><circle cx="8" cy="17" r="2"/>'
ui list '<path d="M4 6h16M4 12h16M4 18h16"/>'
ui details '<path d="M4 6h16M4 12h16M4 18h16"/><path d="M4 9h6M4 15h9M4 21h4" opacity=".55"/>'
ui grid '<rect x="4" y="4" width="7" height="7" rx="1.5"/><rect x="13" y="4" width="7" height="7" rx="1.5"/><rect x="4" y="13" width="7" height="7" rx="1.5"/><rect x="13" y="13" width="7" height="7" rx="1.5"/>'
ui compact '<path d="M4 7h16M4 11h16M4 15h16M4 19h16"/>'
ui sort '<path d="M7 4v16M7 20l-3-3M7 20l3-3"/><path d="M14 7h6M14 12h5M14 17h4"/>'
ui foldernew '<path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/><path d="M12 11v5M9.5 13.5h5"/>'
ui fileplus '<path d="M6 3h7l5 5v13a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1z"/><path d="M13 3v5h5"/><path d="M12 11v6M9 14h6"/>'
ui trash '<path d="M4 7h16"/><path d="M9 7V5a1 1 0 0 1 1-1h4a1 1 0 0 1 1 1v2"/><path d="M6 7l1 13a1 1 0 0 0 1 1h8a1 1 0 0 0 1-1l1-13"/><path d="M10 11v6M14 11v6"/>'
ui pencil '<path d="M4 20h4L20 8l-4-4L4 16z"/><path d="M14 6l4 4"/>'
ui move '<path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/><path d="M10 13h6m-2-2 2 2-2 2"/>'
ui copy '<rect x="8" y="8" width="12" height="12" rx="2"/><path d="M16 8V6a2 2 0 0 0-2-2H6a2 2 0 0 0-2 2v8a2 2 0 0 0 2 2h2"/>'
ui external '<path d="M14 4h6v6"/><path d="M20 4l-8 8"/><path d="M18 14v5a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1V7a1 1 0 0 1 1-1h5"/>'
ui close '<path d="M6 6l12 12M18 6L6 18"/>'
ui check '<path d="M4 12.5l5 5L20 6.5"/>'
ui plus '<path d="M12 5v14M5 12h14"/>'
ui minus '<path d="M5 12h14"/>'
ui chevdown '<path d="M6 9l6 6 6-6"/>'
ui chevright '<path d="M9 6l6 6-6 6"/>'
ui dots '<circle cx="6" cy="12" r="1.4" fill="#9aa4b2" stroke="none"/><circle cx="12" cy="12" r="1.4" fill="#9aa4b2" stroke="none"/><circle cx="18" cy="12" r="1.4" fill="#9aa4b2" stroke="none"/>'
ui filter '<path d="M4 5h16l-6 7v6l-4 2v-8z"/>'
ui drive '<rect x="3" y="6" width="18" height="5" rx="2"/><rect x="3" y="13" width="18" height="5" rx="2"/><path d="M7 8.5h.01M7 15.5h.01"/>'
ui clock '<circle cx="12" cy="12" r="8"/><path d="M12 7v5l3 2"/>'
ui info '<circle cx="12" cy="12" r="8"/><path d="M12 11v5M12 8h.01"/>'
ui warning '<path d="M12 4l9 16H3z"/><path d="M12 10v4M12 17h.01"/>'
ui star '<path d="M12 4l2.4 5 5.6.7-4 3.9 1 5.4-5-2.7-5 2.7 1-5.4-4-3.9 5.6-.7z"/>'
ui lock '<rect x="5" y="10" width="14" height="10" rx="2"/><path d="M8 10V7a4 4 0 0 1 8 0v3"/>'
ui image '<rect x="3" y="4" width="18" height="16" rx="2"/><circle cx="8.5" cy="9.5" r="1.8"/><path d="M4 17l5-5 4 4 3-2 4 4"/>'
ui window '<rect x="3" y="5" width="18" height="14" rx="2"/><path d="M3 9h18"/>'
ui monitor '<rect x="2" y="4" width="20" height="13" rx="2"/><path d="M9 21h6M12 17v4"/>'
ui tag '<path d="M3 12V5a2 2 0 0 1 2-2h7l9 9-9 9z"/><circle cx="8" cy="8" r="1.4"/>'
ui download '<path d="M12 4v10"/><path d="M8 11l4 4 4-4"/><path d="M4 19h16"/>'
ui upload '<path d="M12 20V10"/><path d="M8 13l4-4 4 4"/><path d="M4 5h16"/>'
ui sidebar '<rect x="3" y="4" width="18" height="16" rx="2"/><path d="M9 4v16"/>'
ui tree '<path d="M12 6.5V10M12 10H6.5v3.5M12 10h5.5v3.5"/><circle cx="12" cy="4.5" r="2"/><circle cx="6" cy="15.5" r="2"/><circle cx="18" cy="15.5" r="2"/>'
ui file '<path d="M6 3h7l5 5v13a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1z"/><path d="M13 3v5h5"/>'
ui sun '<circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M2 12h2M20 12h2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M19.1 4.9l-1.4 1.4M6.3 17.7l-1.4 1.4"/>'
ui moon '<path d="M20 14.5A8.5 8.5 0 0 1 9.5 4a8.5 8.5 0 1 0 10.5 10.5z"/>'

# ---------------------------------------------------------------- file icons

ficon folder '<path fill="#e3b341" d="M3 6a2 2 0 0 1 2-2h4.2l2 2.4H19a2 2 0 0 1 2 2V18a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/><path fill="#f2cc60" d="M3 10h18v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/>'
ficon folderopen '<path fill="#e3b341" d="M3 6a2 2 0 0 1 2-2h4.2l2 2.4H19a2 2 0 0 1 2 2v1H3z"/><path fill="#f2cc60" d="M3 10.5h18l-2.4 7.1a2 2 0 0 1-1.9 1.4H5a2 2 0 0 1-2-2z"/>'
ficon file '<path fill="#8b98a9" d="M6 3h7l5 5v13a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1z"/><path fill="#c9d1d9" d="M13 3l5 5h-5z"/>'
ficon image '<path fill="#3fb950" d="M4 4h16a1 1 0 0 1 1 1v14a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1V5a1 1 0 0 1 1-1z"/><path fill="#0f1f14" d="M3 17l5-6 4 5 3-3 6 6v2H3z"/><circle cx="8" cy="8.5" r="2" fill="#0f1f14"/>'
ficon video '<path fill="#f85149" d="M4 5h16a1 1 0 0 1 1 1v12a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1V6a1 1 0 0 1 1-1z"/><path fill="#2b0d0c" d="M10 8.5l6 3.5-6 3.5z"/>'
ficon audio '<path fill="#d2a8ff" d="M20 3v11.2a3.4 3.4 0 1 1-2-3.1V6.6l-7 1.6v8.6a3.4 3.4 0 1 1-2-3.1V6.4z"/>'
ficon pdf '<path fill="#ff7b72" d="M6 3h7l5 5v13a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1z"/><path fill="#2b0d0c" d="M13 3l5 5h-5z"/><path fill="#fff" d="M7.5 11h2.2c1.4 0 2.3.8 2.3 2s-.9 2-2.3 2H9v2H7.5zm1.5 1.2v1.6h.6c.6 0 .9-.3.9-.8s-.3-.8-.9-.8z"/>'
ficon document '<path fill="#58a6ff" d="M6 3h7l5 5v13a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1z"/><path fill="#0b2545" d="M13 3l5 5h-5z"/><path fill="#0b2545" d="M8 12h8v1.6H8zm0 3.2h8v1.6H8zm0 3.2h5v1.6H8z"/>'
ficon spreadsheet '<path fill="#3fb950" d="M6 3h7l5 5v13a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1z"/><path fill="#0f1f14" d="M13 3l5 5h-5z"/><path fill="#0f1f14" d="M8 11h8v1.4H8zm0 3.2h8v1.4H8zm0 3.2h8v1.4H8zM11 10.2h1.4v9h-1.4z"/>'
ficon presentation '<path fill="#ff9f40" d="M6 3h7l5 5v13a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1z"/><path fill="#4a2600" d="M13 3l5 5h-5z"/><path fill="#4a2600" d="M8 16l3-4 2.5 2.5L16 11v5z"/>'
ficon archive '<path fill="#f0883e" d="M6 3h7l5 5v13a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1z"/><path fill="#3d1a00" d="M13 3l5 5h-5z"/><rect x="7" y="10.5" width="10" height="6" rx="1" fill="#3d1a00"/><path fill="#f0b17a" d="M11 10.5h2v6h-2z"/>'
ficon code '<path fill="#39c5cf" d="M6 3h7l5 5v13a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1z"/><path fill="#06333a" d="M13 3l5 5h-5z"/><path fill="none" stroke="#06333a" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" d="M10.4 12.6L8 15l2.4 2.4M13.6 12.6L16 15l-2.4 2.4"/>'
ficon config '<path fill="#8b949e" d="M6 3h7l5 5v13a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1z"/><path fill="#24292f" d="M13 3l5 5h-5z"/><path fill="none" stroke="#24292f" stroke-width="1.5" stroke-linecap="round" d="M8 11h8M8 15h8"/><circle cx="11" cy="11" r="1.7" fill="#f0f6fc"/><circle cx="14" cy="15" r="1.7" fill="#f0f6fc"/>'
ficon disk '<path fill="#a371f7" d="M3 6h18a1 1 0 0 1 1 1v10a1 1 0 0 1-1 1H3a1 1 0 0 1-1-1V7a1 1 0 0 1 1-1z"/><path fill="#2b1a47" d="M2 12h20v2H2z"/><circle cx="17.5" cy="13" r="1" fill="#f0f6fc"/>'
ficon link '<path fill="#79c0ff" d="M6 3h7l5 5v13a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1z"/><path fill="#0b2545" d="M13 3l5 5h-5z"/><path fill="none" stroke="#0b2545" stroke-width="1.6" stroke-linecap="round" d="M9 15l6-6M9.5 10.5l1.8-1.8M12.7 15.3l1.8-1.8"/>'
ficon font '<path fill="#e3b341" d="M6 3h7l5 5v13a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1z"/><path fill="#3d1a00" d="M13 3l5 5h-5z"/><path fill="none" stroke="#3d1a00" stroke-width="1.8" stroke-linecap="round" d="M9 18l3-8 3 8M10.2 15.5h3.6"/>'
ficon app '<path fill="#8b98a9" d="M6 3h7l5 5v13a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1z"/><path fill="#c9d1d9" d="M13 3l5 5h-5z"/><circle cx="12" cy="14" r="3.4" fill="#24292f"/>'
ficon hidden '<path fill="#6e7681" d="M6 3h7l5 5v13a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1z"/><path fill="#c9d1d9" d="M13 3l5 5h-5z"/>'

# ------------------------------------------------------- the marks of the
# The languages of the program: a page in the colour of the language and a
# short mark of it. The letters are drawn with a small pixel font, so that
# they stay sharp at every size and need no font of the system.

# The font: three wide and five high, one row of bits for every line.
FONT='A:010 101 111 101 101
B:110 101 110 101 110
C:011 100 100 100 011
D:110 101 101 101 110
E:111 100 110 100 111
F:111 100 110 100 100
G:011 100 101 101 011
H:101 101 111 101 101
I:111 010 010 010 111
J:001 001 001 101 010
K:101 101 110 101 101
L:100 100 100 100 111
M:101 111 111 101 101
N:110 101 101 101 101
O:010 101 101 101 010
P:110 101 110 100 100
Q:010 101 101 111 011
R:110 101 110 101 101
S:011 100 010 001 110
T:111 010 010 010 010
U:101 101 101 101 111
V:101 101 101 101 010
W:101 101 101 111 101
X:101 101 010 101 101
Y:101 101 010 010 010
Z:111 001 010 100 111
0:010 101 101 101 010
1:010 110 010 010 111
2:111 001 111 100 111
3:111 001 111 001 111
4:101 101 111 001 001
5:111 100 111 001 111
6:111 100 111 101 111
7:111 001 001 010 010
8:111 101 111 101 111
9:111 101 111 001 111'

# The letters of a mark, drawn as one path of little rectangles. One letter
# is wider than two, so that a single letter does not look lost.
lang_glyph() {
	awk -v font="$FONT" -v letters="$1" '
	function num(v) {
		s = sprintf("%.2f", v)
		sub(/0+$/, "", s)
		sub(/\.$/, "", s)
		return s
	}
	BEGIN {
		n = split(font, lines, "\n")
		for (i = 1; i <= n; i++) {
			p = index(lines[i], ":")
			letter = substr(lines[i], 1, p - 1)
			m = split(substr(lines[i], p + 1), rows, " ")
			for (r = 1; r <= m; r++)
				bits[letter, r] = rows[r]
		}
		count = length(letters)
		if (count < 1)
			exit
		if (count == 1) {
			cw = 1.8; ch = 1.8; gap = 0
		} else if (count == 2) {
			cw = 1.4; ch = 1.4; gap = 1.4
		} else if (count == 3) {
			cw = 1.05; ch = 1.05; gap = 1.05
		} else if (count == 4) {
			cw = 0.8; ch = 0.8; gap = 0.8
		} else {
			cw = 0.7; ch = 0.7; gap = 0.7
		}
		width = count * 3 * cw + (count - 1) * gap
		x0 = 12 - width / 2
		y0 = 10 + (10 - 5 * ch) / 2
		out = ""
		for (i = 1; i <= count; i++) {
			letter = substr(letters, i, 1)
			left = x0 + (i - 1) * (3 * cw + gap)
			for (r = 1; r <= 5; r++) {
				line = bits[letter, r]
				if (line == "")
					continue
				c = 1
				while (c <= 3) {
					if (substr(line, c, 1) == "1") {
						run = 1
						while (c + run <= 3 && substr(line, c + run, 1) == "1")
							run++
						x = left + (c - 1) * cw
						y = y0 + (r - 1) * ch
						out = out sprintf("M%s %sh%sv%sh-%sz", num(x), num(y),
							num(run * cw), num(ch), num(run * cw))
						c += run
					} else
						c++
				}
			}
		}
		print out
	}'
}

# A mark of letters, the page of the language and the letters in it.
lang() {
	name="$1"; bg="$2"; shade="$3"; letters="$4"
	glyph="$(lang_glyph "$letters")"
	cat >"$TYPE/$name.svg" <<EOF
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24">
<path fill="$bg" d="M6 3h7l5 5v13a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1z"/>
<path fill="$shade" d="M13 3l5 5h-5z"/>
<path fill="$shade" d="$glyph"/>
</svg>
EOF
}

# A pattern of ones and zeros, drawn with the small font. The rows of the
# pattern are given, one after the other, separated by a slash.
bits_glyph() {
	awk -v font="$FONT" -v rows="$1" '
	function num(v) {
		s = sprintf("%.2f", v)
		sub(/0+$/, "", s)
		sub(/\.$/, "", s)
		return s
	}
	BEGIN {
		n = split(font, lines, "\n")
		for (i = 1; i <= n; i++) {
			p = index(lines[i], ":")
			letter = substr(lines[i], 1, p - 1)
			m = split(substr(lines[i], p + 1), bits, " ")
			for (r = 1; r <= m; r++)
				rows_of[letter, r] = bits[r]
		}
		nr = split(rows, pattern, "/")
		cw = 0.95; ch = 0.95; gap = 0.95
		wid = 0
		for (r = 1; r <= nr; r++) {
			w = length(pattern[r]) * 3 * cw + (length(pattern[r]) - 1) * gap
			if (w > wid)
				wid = w
		}
		hei = nr * 5 * ch + (nr - 1) * gap
		y0 = 10 + (10.4 - hei) / 2
		out = ""
		for (r = 1; r <= nr; r++) {
			row = pattern[r]
			roww = length(row) * 3 * cw + (length(row) - 1) * gap
			left = 12 - roww / 2
			top = y0 + (r - 1) * (5 * ch + gap)
			for (i = 1; i <= length(row); i++) {
				c = substr(row, i, 1)
				lx = left + (i - 1) * (3 * cw + gap)
				for (rr = 1; rr <= 5; rr++) {
					line = rows_of[c, rr]
					if (line == "")
						continue
					k = 1
					while (k <= 3) {
						if (substr(line, k, 1) == "1") {
							run = 1
							while (k + run <= 3 && substr(line, k + run, 1) == "1")
								run++
							x = lx + (k - 1) * cw
							y = top + (rr - 1) * ch
							out = out sprintf("M%s %sh%sv%sh-%sz", num(x), num(y),
								num(run * cw), num(ch), num(run * cw))
							k += run
						} else
							k++
					}
				}
			}
		}
		print out
	}'
}

# A mark of a pattern of ones and zeros, the mark of the files that hold
# a program the machine can run.
langb() {
	name="$1"; bg="$2"; shade="$3"; pattern="$4"
	glyph="$(bits_glyph "$pattern")"
	cat >"$TYPE/$name.svg" <<EOF
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24">
<path fill="$bg" d="M6 3h7l5 5v13a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1z"/>
<path fill="$shade" d="M13 3l5 5h-5z"/>
<path fill="$shade" d="$glyph"/>
</svg>
EOF
}

# A mark of a sign, drawn with a line.
langs() {
	name="$1"; bg="$2"; shade="$3"; sign="$4"
	cat >"$TYPE/$name.svg" <<EOF
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24">
<path fill="$bg" d="M6 3h7l5 5v13a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1z"/>
<path fill="$shade" d="M13 3l5 5h-5z"/>
<path fill="none" stroke="$shade" stroke-width="1.3" stroke-linecap="round" stroke-linejoin="round" d="$sign"/>
</svg>
EOF
}

lang js '#f7df1e' '#2b2b26' JS
lang ts '#3178c6' '#d6e7f7' TS
lang py '#3776ab' '#ffd43b' PY
lang rb '#cc342d' '#f5d6d4' RB
lang rs '#b7410e' '#f6ded4' RS
lang go '#00add8' '#00363f' GO
lang c '#659ad2' '#16283c' C
lang php '#777bb4' '#1f2030' PH
lang pl '#39457e' '#d9dcec' PL
lang kt '#7f52ff' '#1e0c3f' KT
lang swift '#f05138' '#3d0c05' SW
lang scala '#dc322f' '#f8d7d5' SC
lang dart '#0175c2' '#cfe4f7' DT
lang ex '#6e4a7e' '#efe0f4' EX
lang erl '#a90533' '#f8ccd9' ER
lang clj '#5881d8' '#dce6fb' CL
lang vue '#41b883' '#0b3a28' VU
lang svelte '#ff3e00' '#3d0c00' SV
lang ps1 '#012456' '#c9d8ee' PS
lang bat '#c1f12e' '#2a3a08' B
lang asm '#6e4b3a' '#efdfd6' AS
lang m '#438eff' '#06182f' M
lang xml '#f1662a' '#3a1408' X
lang yaml '#cb171e' '#f9d6d8' Y
lang toml '#9c4121' '#f3ddd2' T
lang ini '#6c7a89' '#e6ebf0' I
lang make '#6d8086' '#eaf0f2' MK
lang cmake '#064f8c' '#cfe0f4' CM
lang gradle '#02303a' '#c6e1e6' GR
lang env '#ecd53f' '#33300a' EV
lang proto '#4285f4' '#d3e3fd' PB
lang tex '#3d6117' '#dce9d3' TX
lang docker '#2496ed' '#d3e7fb' DK

langs java '#e76f00' '#2a1400' 'M8.4 11.4h6v3.1a3 3 0 0 1-6 0zM14.4 12.4h1.4a1.5 1.5 0 0 1 0 3h-1.4M7.4 19.6h8.4M11.2 9.4c0-1 1.1-1 1.1-2.1'
langs lua '#2c2d72' '#d7d8f2' 'M15.5 10.5a5 5 0 1 0 0 9 5 5 0 0 1 0-9z'
langs hs '#5e5086' '#e0dcf0' 'M9 19.4 12.8 10.6l3.6 8.8'
langs cpp '#00599c' '#bcd9f2' 'M12.6 11.7a3.1 3.1 0 1 0 0 6.6M14.2 13.4v1.6M13.4 14.2h1.6M16 13.4v1.6M15.2 14.2h1.6'
langs cs '#68217a' '#dcc8ef' 'M12.4 11.7a3.1 3.1 0 1 0 0 6.6M14.2 11.5v7M16 11.5v7M13.3 13.4h3.6M13.3 16.6h3.6'
langs css '#1572b6' '#cfe4f7' 'M10.4 10.6v8.8M14 10.6v8.8M7.6 13.2h9.2M7.6 16.8h9.2'
langs scss '#cc6699' '#f8dbe9' 'M10.4 10.6v8.8M14 10.6v8.8M7.6 13.2h9.2M7.6 16.8h9.2'
langs html '#e34f26' '#f7d9d1' 'M10.6 12.2 8.4 15l2.2 2.8M13.4 12.2 15.6 15l-2.2 2.8'
langs sh '#4eaa25' '#dbf3d0' 'M12 10.4v9.2M9.9 12.2h4.2a1.7 1.7 0 0 1 0 3.4H9.9a1.7 1.7 0 0 0 0 3.4h4.2'
langs json '#cbcb41' '#2e2f08' 'M11 11.8H9.8v1.6a1.4 1.4 0 0 1-1.4 1.4 1.4 1.4 0 0 1 1.4 1.4v1.6H11M13 11.8h1.2v1.6a1.4 1.4 0 0 0 1.4 1.4 1.4 1.4 0 0 0-1.4 1.4v1.6H13'
langs sql '#336791' '#d3e0ee' 'M8 11.6a4 1.6 0 1 0 8 0 4 1.6 0 1 0-8 0M8 11.6v6.8a4 1.6 0 0 0 8 0v-6.8M8 14.4a4 1.6 0 0 0 8 0'
langs diff '#8b949e' '#1c2128' 'M12 11.4v4M10 13.4h4M9.4 17.6h5.2'

# The files that hold a program the machine can run: a pattern of ones
# and zeros on a page of slate.
langb binary '#3a434f' '#e2e8f0' '101/011'

# The programs of a kind that is well known carry their name on the page
# of slate, so that they are told apart at a glance.
lang exe '#3a434f' '#e2e8f0' EXE
lang dll '#3a434f' '#e2e8f0' DLL
lang msi '#3a434f' '#e2e8f0' MSI
lang so '#3a434f' '#e2e8f0' SO
lang bin '#3a434f' '#e2e8f0' BIN
lang appimage '#3a434f' '#e2e8f0' AI
lang o '#3a434f' '#e2e8f0' O
lang a '#3a434f' '#e2e8f0' A
lang lib '#3a434f' '#e2e8f0' LIB
lang elf '#3a434f' '#e2e8f0' ELF
lang wasm '#3a434f' '#e2e8f0' WASM
lang pyc '#3a434f' '#e2e8f0' PYC
lang ko '#3a434f' '#e2e8f0' KO
lang com '#3a434f' '#e2e8f0' COM
lang sys '#3a434f' '#e2e8f0' SYS
lang run '#3a434f' '#e2e8f0' RUN
lang dylib '#3a434f' '#e2e8f0' DYL
# The bundle of a macOS is not a file of the program kind but a folder
# dressed as a file, so it carries a mark of its own.
lang macapp '#3a434f' '#e2e8f0' APP

# ---------------------------------------------------- the marks of the pictures
# The pictures: every kind of picture has a page of a colour of its own
# with the name of the kind on it. The colour of the pictures that are
# shown in the world is the colour of the maker of them, the colour of
# the pictures that are drawn by a machine is the colour of the machine.
lang jpg '#4a90d9' '#ffffff' JPG
lang png '#e69138' '#33210a' PNG
lang gif '#d45ea8' '#ffffff' GIF
lang bmp '#78889a' '#ffffff' BMP
lang webp '#1aa98b' '#ffffff' WEB
lang svg '#f06449' '#ffffff' SVG
lang tif '#2f7d8c' '#ffffff' TIF
lang avif '#7cb342' '#16240c' AVIF
lang heic '#35507a' '#ffffff' HEI
lang ico '#00a4ef' '#ffffff' ICO
lang jxl '#6b5bd2' '#ffffff' JXL
lang psd '#31a8ff' '#ffffff' PSD
lang xcf '#7a6a55' '#ffffff' XCF
# The pictures that come straight out of a camera are the pictures of
# the maker of the camera.
lang raw '#55636b' '#ffffff' RAW
lang cr2 '#b3261e' '#ffffff' CR2
lang cr3 '#8f1c17' '#ffffff' CR3
lang nef '#f2c200' '#2b2200' NEF
lang arw '#3b3b6b' '#ffffff' ARW
lang dng '#232323' '#ffa640' DNG
lang orf '#0068b7' '#ffffff' ORF
lang rw2 '#0f6e8c' '#ffffff' RW2

echo "icons/ui:   $(ls "$UI" | wc -l)"
echo "icons/uiw:  $(ls "$UIW" | wc -l)"
echo "icons/type: $(ls "$TYPE" | wc -l)"
