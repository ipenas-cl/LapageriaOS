#!/bin/sh
# SMF-01: fin real de la imagen del kernel (kernel.bin + .bss), en bytes desde
# la dirección de carga, tal como lo dispone `nasm -f bin`.
#
# Uso: scripts/kimage_end.sh kernel.bin kernel.asm
# Imprime: <inicio de .bss> <fin de .bss> (offsets desde el inicio de la imagen;
# el fin es __bss_end, el primer byte que el kernel ya no usa).
#
# Sumar solo los resb/resw/resd/resq de la .bss no da el fin: nasm alinea el
# inicio de la sección (`section .bss align=N`, 4096 hoy) después de .text +
# .data, y cada `align N, resb 1` / `alignb N` dentro de la .bss rellena hasta
# N - 1 bytes (las pilas `kstk_area` van alineadas a 4096). Con esa suma el fin
# quedaba hasta ~8 KiB corto: el kernel de SMF-01 tiene __bss_end en 0x610EE8
# y la suma daba 0x60FE94, así que tests/stage2_big_test.sh comparaba como
# "intacto" el trozo de 0x610000, que el kernel limpia (es su .bss).
# Las alineaciones son relativas al inicio de la sección (`$$`), que está
# alineado a N de la sección; la imagen empieza alineada a 4096.
# Cualquier otra línea dentro de la .bss es un error: mejor fallar que
# subestimar el fin otra vez.
set -eu
[ "$#" -eq 2 ] || { echo "usage: kimage_end.sh kernel.bin kernel.asm" >&2; exit 1; }
size=$(wc -c < "$1" | tr -d ' ')
awk -v size="$size" '
function up(x, a) { return a > 1 ? int((x + a - 1) / a) * a : x }
/^section \.bss( |$)/ && !s && !done {
    pend = 1
    for (i = 3; i <= NF; i++) if ($i ~ /^align=[0-9]+$/) { split($i, kv, "="); sal = kv[2] + 0 }
    next
}
/^__bss_start:$/ && pend { s = 1; start = up(size, sal); off = start; next }
/^__bss_end:$/ && s { s = 0; done = 1; next }
!s { next }
/^$/ || /^section \.bss$/ { next }
/^[A-Za-z_.][A-Za-z_0-9.]*: res[bwdq] [0-9]+$/ {
    w = ($2 == "resb") ? 1 : ($2 == "resw") ? 2 : ($2 == "resd") ? 4 : 8
    off += $3 * w; next
}
/^align [0-9]+, resb 1$/ { a = $2; sub(/,$/, "", a); off = up(off, a + 0); next }
/^alignb [0-9]+$/ { off = up(off, $2 + 0); next }
{ printf "kimage_end: línea de .bss que no sé medir (%d): %s\n", NR, $0 > "/dev/stderr"; bad = 1; exit 1 }
END {
    if (bad) exit 1
    if (!done) { print "kimage_end: no encontré section .bss / __bss_start / __bss_end" > "/dev/stderr"; exit 1 }
    print start, off
}' "$2"
