#!/usr/bin/env bash
# BOOT-02: un kernel grande de verdad, por BIOS y por UEFI.
#
# Se arma un kernel aparte (make KERNEL_PAD_KIB=N en <build>/kbig; el build
# normal no cambia) con N KiB de relleno en .data (pad.lap, importado solo con
# esa variable). La .bss queda DESPUÉS del relleno: N se calcula para que el
# fin de imagen (kernel.bin + .bss) caiga a 64 KiB del tope de la región
# (KERNEL_IMAGE_MIB), así que la prueba no depende del tamaño de hoy del kernel
# y no vuelve a quedar con un margen "justo". Se exige:
#   kernel.bin > 2 MiB y kernel.bin + .bss > 3 MiB (si no, la prueba no prueba
#   la segunda página de 2 MiB y falla).
# BIOS (imagen de <build>/kbig) y UEFI (BOOTX64.EFI y kernel.bin de
# <build>/kbig/uefi/esp): prompt, `hh on text=0xffffffff80400000`, `nx` sin
# fail con wx=0 huge=0 y leaves = code + nx, la .bss del `nx map` después de
# kernel.bin y hasta más allá de
# 3 MiB de imagen, `pmm edge` (con `image-end -> notowned`) y `vm map ok`.
# Por BIOS además se vuelca con el monitor lo que el kernel no toca del
# relleno por encima de 2 MiB (físico 0x600000..) y se compara con el archivo.
# Sin firmware UEFI la parte UEFI se informa como SKIP (igual que make
# qemu-test), nunca como ok.
#
# Por qué la .bss ya no empieza pasados 3 MiB (SCHED, y sigue en
# SHELL-PREEMPT): el fin de imagen va a 64 KiB (+ hasta 8 KiB de align) del
# tope de 4 MiB, así que la .bss empezaría pasados 3 MiB solo si midiera menos
# de 1 MiB - 72 KiB = 974848 bytes; mide 998457 (las pilas de las 8 ranuras de
# proceso son 512 KiB). En su lugar, relaciones exactas que no dependen del
# tamaño: el fin de imagen a lo sumo a 76 KiB del tope (64 KiB, 8 KiB de align y el redondeo a KiB del relleno), la .bss donde
# la pone nasm (scripts/kimage_end.sh: borde de página después de kernel.bin,
# con sus align internos; el kernel en ejecución lo confirma exacto), y
# todo lo de kernel.bin por encima de 2 MiB (2 MiB menos la .bss y el margen)
# volcado y comparado. Sigue cubriendo: kernel.bin > 2 MiB (la segunda página
# de 2 MiB), la .bss más allá de 3 MiB, el relleno en memoria, BIOS y UEFI.
#
# Uso: tests/qemu_bigkernel_test.sh <dir_build> <KERNEL_IMAGE_MIB>
# Necesita: make, qemu-system-x86_64, socat, y el compilador (COPIHUE=).
set -u
B=${1:-build}
MIB=${2:-}
COP=${COPIHUE:-$B/copihue/copihue}
KB=$B/kbig
TMP=$(mktemp -d)
SERIAL=$TMP/serial.log
MON=$TMP/mon.sock
QPID=""
stop_qemu() {
    if [ -n "${QPID:-}" ] && kill -0 "$QPID" 2>/dev/null; then
        echo quit | socat - UNIX-CONNECT:"$MON" >/dev/null 2>&1 || true
        local i
        for i in $(seq 30); do
            kill -0 "$QPID" 2>/dev/null || break
            sleep 0.1
        done
        kill "$QPID" 2>/dev/null || true
    fi
    [ -n "${QPID:-}" ] && wait "$QPID" 2>/dev/null
    QPID=""
}
trap 'stop_qemu; rm -rf "$TMP"' EXIT
fail() {
    echo "FAIL (big kernel): $*"
    [ -f "$SERIAL" ] && { echo "--- serial ---"; tr -d '\r' < "$SERIAL" | tail -30; }
    exit 1
}

[ -n "$MIB" ] || fail "falta KERNEL_IMAGE_MIB (uso: $0 <dir_build> <KERNEL_IMAGE_MIB>)"
for f in "$B/kernel.bin" "$B/kernel.asm" "$COP"; do
    [ -e "$f" ] || fail "falta $f"
done
# SMF-01: inicio y fin reales de la .bss (offsets desde 0x400000), con las
# alineaciones de nasm; ver scripts/kimage_end.sh.
layout_of() {
    sh "$(dirname "$0")/../scripts/kimage_end.sh" "$1/kernel.bin" "$1/kernel.asm"
}
REGION=$((MIB * 1048576))
END=$((0x400000 + REGION))
ksize=$(wc -c < "$B/kernel.bin" | tr -d ' ')
lay=$(layout_of "$B") || fail "scripts/kimage_end.sh no pudo medir $B/kernel.asm"
kend=${lay#* }
bss=$((kend - ${lay% *}))
# 64 KiB de margen hasta el tope y 8 KiB para los align 4096 que mueve el relleno.
PAD=$(( (REGION - 65536 - 8192 - kend) / 1024 ))
[ "$PAD" -gt 0 ] || fail "el kernel normal ya no deja lugar para el relleno (kernel.bin $ksize + .bss $bss en $REGION)"

rm -rf "$KB"
log=$TMP/make.log
make -s BUILD_DIR="$KB" COPIHUE="$COP" KERNEL_PAD_KIB="$PAD" "$KB/lapageriaos.img" "$KB/uefi/esp/EFI/BOOT/BOOTX64.EFI" "$KB/uefi/esp/kernel.bin" > "$log" 2>&1 \
    || { cat "$log"; fail "make KERNEL_PAD_KIB=$PAD no armó el kernel grande"; }
bsize=$(wc -c < "$KB/kernel.bin" | tr -d ' ')
blay=$(layout_of "$KB") || fail "scripts/kimage_end.sh no pudo medir $KB/kernel.asm"
bbss_at=${blay% *}
bkend=${blay#* }
bbss=$((bkend - bbss_at))
bend=$((0x400000 + bkend))
grep -q '^kernel_pad:' "$KB/kernel.asm" || fail "kernel.asm no tiene el relleno (kernel_pad)"
[ "$bsize" -gt 2097152 ] || fail "kernel.bin del build grande mide $bsize: no pasa de 2 MiB"
[ "$bkend" -gt 3145728 ] || fail "kernel.bin + .bss llegan al offset $bkend: no pasa de 3 MiB"
[ "$bend" -le "$END" ] || fail "fin de imagen 0x$(printf '%x' "$bend") pasa de 0x$(printf '%x' "$END")"
# SHELL-PREEMPT: el relleno llena de verdad la región: el fin de imagen queda
# a lo sumo a 64 KiB + 8 KiB (los align 4096) + 4 KiB (el relleno va en KiB
# enteros, redondeado hacia abajo) del tope, sea cual sea el tamaño
# del kernel normal. Así toda la segunda página de 2 MiB, hasta 76 KiB del
# tope, es kernel.bin o .bss.
[ $((END - bend)) -le $((65536 + 8192 + 4096)) ] || fail "fin de imagen 0x$(printf '%x' "$bend") a $((END - bend)) bytes del tope: el relleno no llena la región"
printf 'ok   kernel grande armado: relleno %s KiB, kernel.bin %s bytes (%s sectores), .bss %s, fin de imagen 0x%x (tope 0x%x)\n' \
    "$PAD" "$bsize" $(( (bsize + 511) / 512 )) "$bbss" "$bend" "$END"

has() { tr -d '\r' < "$SERIAL" | grep -qx "$1"; }
hasre() { tr -d '\r' < "$SERIAL" | grep -qE "$1"; }
. "$(dirname "$0")/qemu_mon.sh"
# wait_for <regex> <décimas de segundo>
wait_for() {
    local i
    for ((i = 0; i < $2; i++)); do
        hasre "$1" && return 0
        kill -0 "$QPID" 2>/dev/null || { hasre "$1" && return 0; return 1; }
        sleep 0.1
    done
    return 1
}
typewait() {
    local before n i s=$1 c k
    before=$(grep -c "lapageria> " "$SERIAL" 2>/dev/null || true)
    for ((i = 0; i < ${#s}; i++)); do
        c=${s:i:1}
        case "$c" in " ") k=spc ;; *) k=$c ;; esac
        mon "sendkey $k"
    done
    mon "sendkey ret"
    for i in $(seq "$2"); do
        n=$(grep -c "lapageria> " "$SERIAL" 2>/dev/null || true)
        [ "${n:-0}" -gt "${before:-0}" ] && return 0
        sleep 0.1
    done
    fail "$WHO: no volvió el prompt después de '$1'"
}

# check_kernel <BIOS|UEFI>: lo que el kernel grande tiene que mostrar.
check_kernel() {
    WHO=$1
    wait_for '^lapageria> ' "${BIG_WAIT:-1800}" || fail "$WHO: el kernel grande no llegó al prompt"
    has "hh on text=0xffffffff80400000" || fail "$WHO: falta 'hh on text=0xffffffff80400000'"
    hasre '^pmm fail' && fail "$WHO: el PMM informó una falla"
    typewait "nx" 300
    typewait "pmm edge" 900
    typewait "vm map" 300
    local clean
    clean=$(tr -d '\r' < "$SERIAL")
    printf '%s\n' "$clean" | grep -Eq '^(nx|hh) fail' && fail "$WHO: $(printf '%s\n' "$clean" | grep -E '^(nx|hh) fail' | head -1)"
    local audit
    audit=$(printf '%s\n' "$clean" | sed -n 's/^nx ok audit wx=\([0-9]*\) leaves=\([0-9]*\) code=\([0-9]*\) nx=\([0-9]*\) huge=\([0-9]*\)$/\1 \2 \3 \4 \5/p' | head -1)
    [ -n "$audit" ] || fail "$WHO: falta 'nx ok audit ...'"
    set -- $audit
    [ "$1" -eq 0 ] && [ "$5" -eq 0 ] || fail "$WHO: nx audit con W+X ($1) o páginas grandes ($5)"
    [ "$2" -eq $(($3 + $4)) ] || fail "$WHO: nx audit leaves=$2 no es code+nx ($3+$4)"
    local map
    map=$(printf '%s\n' "$clean" | sed -n 's/^nx map text \(0x[0-9a-f]*\) \(0x[0-9a-f]*\) data \(0x[0-9a-f]*\) \(0x[0-9a-f]*\) bss \(0x[0-9a-f]*\) \(0x[0-9a-f]*\)$/\5 \6/p' | head -1)
    [ -n "$map" ] || fail "$WHO: falta 'nx map'"
    set -- $map
    # nx map imprime 32 bits: 0x80400000 es la imagen. La .bss va después del
    # relleno (pasado kernel.bin, que pasa de 2 MiB) y llega más allá de 3 MiB.
    # SCHED: antes se exigía que empezara pasados 3 MiB, lo que solo vale con
    # una .bss de menos de 1 MiB - 72 KiB (974848 bytes: el fin de imagen va a
    # 64 KiB + 8 KiB del tope de 4 MiB); con las pilas de las 8 ranuras de
    # proceso mide 997753 bytes (a718acf) y 998457 (SHELL-PREEMPT).
    # SHELL-PREEMPT: en vez de umbrales fijos, relaciones con lo que dice el
    # build. SMF-01: ahora exactas: el kernel en ejecución (bss_start() y
    # bss_end()) tiene que dar justo lo que calcula scripts/kimage_end.sh
    # (.bss alineada a 4096 después de kernel.bin, con sus align internos), lo
    # mismo que usan make y tests/stage2_big_test.sh para el fin de imagen.
    [ $(($1)) -ge $((0x80400000 + bsize)) ] || fail "$WHO: la .bss empieza en $1, antes del fin de kernel.bin ($bsize bytes)"
    [ $(($1)) -eq $((0x80400000 + bbss_at)) ] || fail "$WHO: la .bss empieza en $1 y scripts/kimage_end.sh dice 0x$(printf "%x" $((0x80400000 + bbss_at)))"
    [ $(($2)) -eq $((0x80400000 + bkend)) ] || fail "$WHO: la .bss termina en $2 y scripts/kimage_end.sh dice 0x$(printf "%x" $((0x80400000 + bkend)))"
    [ $(($2)) -gt $((0x80700000)) ] || fail "$WHO: la .bss termina en $2, antes de 3 MiB de imagen"
    [ $(($2)) -le $((0x80000000 + END)) ] || fail "$WHO: la .bss termina en $2, pasado el tope"
    printf '%s\n' "$clean" | grep -Eq '^pmm edge fail' && fail "$WHO: $(printf '%s\n' "$clean" | grep '^pmm edge fail' | head -1)"
    printf '%s\n' "$clean" | grep -qx 'pmm edge image -> notowned' || fail "$WHO: falta 'pmm edge image -> notowned'"
    printf '%s\n' "$clean" | grep -qx 'pmm edge image-end -> notowned' || fail "$WHO: falta 'pmm edge image-end -> notowned'"
    printf '%s\n' "$clean" | grep -Eq '^pmm edge ok frames=[0-9]+ hole=0x[0-9a-f]{16}$' || fail "$WHO: falta 'pmm edge ok frames=...'"
    printf '%s\n' "$clean" | grep -Eq '^vm map fail' && fail "$WHO: $(printf '%s\n' "$clean" | grep '^vm map fail' | head -1)"
    printf '%s\n' "$clean" | grep -Eq '^vm map ok unmap=frame invlpg=fault kpde=3 ' || fail "$WHO: falta 'vm map ok ...'"
    echo "ok   $WHO: kernel grande en el prompt, hh on, nx audit wx=0 huge=0 leaves=$(printf '%s\n' "$audit" | cut -d' ' -f2), bss $1..$2, pmm edge (image, image-end) y vm map ok"
}

# --- BIOS -----------------------------------------------------------------
: > "$SERIAL"
qemu-system-x86_64 -cpu qemu64 -drive format=raw,file="$KB/lapageriaos.img" \
    -display none -no-reboot -nic none -serial file:"$SERIAL" \
    -monitor unix:"$MON",server,nowait &
QPID=$!
check_kernel BIOS
# El relleno (0xA5) es lo último de .data, así que es la cola de kernel.bin, y
# el kernel no lo escribe. De 2 MiB de imagen (físico 0x600000) al final del
# archivo, la memoria tiene que ser 0xA5: un trozo de 64 KiB que no se copió,
# o que cayó en otra dirección, no lo es.
padb=$((PAD * 1024))
[ "$(tail -c "$padb" "$KB/kernel.bin" | LC_ALL=C tr -d '\245' | wc -c | tr -d ' ')" = 0 ] \
    || fail "los últimos $padb bytes de kernel.bin no son el relleno 0xA5"
off=2097152
len=$((bsize - off))
# Más de 512 KiB por encima de 2 MiB: 8 trozos de 64 KiB de la etapa 2. SCHED:
# antes se exigía más de 1 MiB, pero el relleno se calcula para que kernel.bin
# + .bss lleguen a 64 KiB del tope de 4 MiB, y con la .bss de 974 KiB (las pilas
# de las 8 ranuras) quedan unos 1001 KiB. SHELL-PREEMPT: además, lo que hay
# por encima de 2 MiB es exactamente lo que deja la .bss: 2 MiB menos la .bss
# y el margen (como mucho 72 KiB y los align de la .bss, 8 KiB), así que
# todo lo que no es .bss en la segunda página se vuelca y se compara.
[ $((bsize - padb)) -lt "$off" ] && [ "$len" -gt 524288 ] || fail "BIOS: el relleno no cubre 2 MiB..fin del archivo"
[ "$len" -ge $((2097152 - 65536 - 8192 - 8192 - bbss)) ] || fail "BIOS: solo $len bytes de kernel.bin por encima de 2 MiB, con .bss $bbss (esperaba al menos $((2097152 - 81920 - bbss)))"
rm -f "$TMP/dump.bin"
(echo "pmemsave $((0x400000 + off)) $len \"$TMP/dump.bin\""; sleep 1) | socat - UNIX-CONNECT:"$MON" >/dev/null 2>&1
for _ in $(seq 50); do
    [ "$(wc -c < "$TMP/dump.bin" 2>/dev/null | tr -d ' ')" = "$len" ] && break
    sleep 0.1
done
[ "$(wc -c < "$TMP/dump.bin" 2>/dev/null | tr -d ' ')" = "$len" ] || fail "BIOS: pmemsave no escribió $len bytes"
[ "$(LC_ALL=C tr -d '\245' < "$TMP/dump.bin" | wc -c | tr -d ' ')" = 0 ] \
    || fail "BIOS: la memoria en 0x600000..0x$(printf '%x' $((0x400000 + bsize))) no es el relleno de kernel.bin"
echo "ok   BIOS: los $len bytes de kernel.bin por encima de 2 MiB (físico 0x600000..0x$(printf '%x' $((0x400000 + bsize)))) están en memoria"
stop_qemu

# --- UEFI -----------------------------------------------------------------
if [ -z "${OVMF_CODE:-}" ] && [ -z "${OVMF_BIOS:-}" ]; then
    echo "SKIP big kernel UEFI: no hay firmware UEFI (OVMF_CODE/OVMF_BIOS); el kernel grande NO se arrancó por UEFI"
    echo "ok   qemu_bigkernel_test (BIOS)"
    exit 0
fi
if [ -n "${OVMF_CODE:-}" ]; then
    fw=(-drive "if=pflash,format=raw,unit=0,readonly=on,file=$OVMF_CODE")
    if [ -n "${OVMF_VARS:-}" ]; then
        cp "$OVMF_VARS" "$TMP/vars.fd"
        fw+=(-drive "if=pflash,format=raw,unit=1,file=$TMP/vars.fd")
    fi
else
    fw=(-bios "$OVMF_BIOS")
fi
: > "$SERIAL"
rm -f "$MON"
qemu-system-x86_64 -machine q35 -m 256 "${fw[@]}" \
    -drive "format=raw,file=fat:rw:$KB/uefi/esp" -net none \
    -display none -no-reboot -serial "file:$SERIAL" \
    -monitor unix:"$MON",server,nowait &
QPID=$!
sleep 0.5
want=$(printf 'uefi: esp kernel.bin size=0x%08x' "$bsize")
wait_for '^lapageria> ' "${BIG_WAIT:-1800}" || fail "UEFI: el kernel grande no llegó al prompt"
has "$want" || fail "UEFI: se esperaba '$want'"
has "uefi: kernel at=0x00400000" || fail "UEFI: el kernel no quedó en 0x400000"
check_kernel UEFI
stop_qemu
echo "ok   qemu_bigkernel_test"
