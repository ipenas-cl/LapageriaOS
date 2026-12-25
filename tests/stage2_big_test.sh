#!/usr/bin/env bash
# SG-02 / BOOT-02: la etapa 2 tiene que cargar un kernel del tamaño máximo del
# layout, no solo el de hoy. El máximo es el tope de la etapa 2
# (`dw N; // KERNEL_SECTOR_CAP` en build/stage2.lap, que make exige igual a
# KERNEL_IMAGE_MIB * 2048): se lee de ahí, no es un número fijo de la prueba.
#
# 1. Imagen aparte con build/kernel.bin seguido de bytes aleatorios hasta el
#    tope, la etapa 2 recompilada pidiendo el tope. El kernel arranca igual (lo
#    que está después de su .bss no lo toca: sigue en la región reservada). Con
#    el monitor de QEMU se vuelca la memoria física desde el primer múltiplo de
#    64 KiB después del fin real de la imagen (__bss_end, de
#    scripts/kimage_end.sh) hasta el fin de la región y se compara
#    con el archivo. Si un trozo no se copió, o cayó en otra dirección, difiere.
#    Si el kernel crece tanto que no queda un trozo intacto, la parte 2 sigue
#    comprobando la copia entera.
# 2. Segunda carga, misma etapa 2: `cli; hlt; jmp -3` más bytes aleatorios
#    hasta el tope. No escribe memoria: toda la región tiene que ser igual al
#    archivo (todos los trozos de 64 KiB) y RIP tiene que estar en ese alto.
# 3. Bordes del marcador (BOOT-02), con la carga de alto:
#      1        se acepta: RIP en la carga.
#      0        "Kernel empty!" en VGA, sin salto (RIP fuera de la imagen).
#      tope+1   "Kernel size!"  en VGA, sin salto.
#      0xFFFF   "Kernel size!"  (el bit 15 haría pasar el `>` con signo).
#    El tope mismo es la parte 2. Ninguno de los rechazos imprime el prompt
#    ni `hh on` por COM1.
# Uso: tests/stage2_big_test.sh [dir_build]
# Necesita: qemu-system-x86_64, socat, y build/copihue/copihue (o COPIHUE=).
set -u
B=${1:-build}
COP=${COPIHUE:-$B/copihue/copihue}
TMP=$(mktemp -d)
QPID=""
stop_qemu() {
    if [ -n "$QPID" ] && kill -0 "$QPID" 2>/dev/null; then
        echo quit | socat - UNIX-CONNECT:"$TMP/mon.sock" >/dev/null 2>&1 || true
        sleep 0.3
        kill "$QPID" 2>/dev/null || true
    fi
    [ -n "$QPID" ] && wait "$QPID" 2>/dev/null
    QPID=""
}
trap 'stop_qemu; rm -rf "$TMP"' EXIT
fail() { echo "FAIL (stage2 big): $*"; [ -f "$TMP/mon.out" ] && { echo "--- monitor ---"; tr -d "\r" < "$TMP/mon.out" | tail -c 300; echo; }; [ -f "$TMP/serial.log" ] && tr -d '\r' < "$TMP/serial.log" | tail -20; exit 1; }

for f in "$B/kernel.bin" "$B/boot.bin" "$B/stage2.lap" "$COP"; do
    [ -e "$f" ] || fail "falta $f"
done
SECT=$(sed -n 's/^    dw \([0-9][0-9]*\); \/\/ KERNEL_SECTOR_CAP$/\1/p' "$B/stage2.lap")
[ -n "$SECT" ] && [ "$SECT" -gt 0 ] || fail "build/stage2.lap no tiene 'dw N; // KERNEL_SECTOR_CAP' (etapa 2 de antes de BOOT-02)"
total=$((SECT * 512))
CHUNKS=$((total / 65536))

# stage2_for <marcador> <salida.bin>: la etapa 2 de build/ pidiendo <marcador>.
stage2_for() {
    sed 's|^    dw [0-9]*; // KERNEL_SECTORS$|    dw '"$1"'; // KERNEL_SECTORS|' "$B/stage2.lap" > "$TMP/st.lap"
    grep -q "^    dw $1; // KERNEL_SECTORS$" "$TMP/st.lap" || fail "no se pudo fijar KERNEL_SECTORS=$1"
    "$COP" --flat 0x8200 -o "$2" "$TMP/st.lap" >/dev/null 2>&1 || fail "no compila stage2 con el marcador $1"
    [ "$(wc -c < "$2" | tr -d ' ')" -le 4096 ] || fail "stage2 pasa de 8 sectores"
}
# mkimg <stage2.bin> <carga>: disco de 9 + SECT sectores, como el de make.
mkimg() {
    dd if=/dev/zero of="$TMP/big.img" bs=512 count=$((9 + SECT)) status=none
    dd if="$B/boot.bin" of="$TMP/big.img" conv=notrunc status=none
    dd if="$1" of="$TMP/big.img" bs=512 seek=1 conv=notrunc status=none
    dd if="$2" of="$TMP/big.img" bs=512 seek=9 conv=notrunc status=none
}
start_qemu() {
    rm -f "$TMP/mon.sock" "$TMP/dump.bin"
    : > "$TMP/serial.log"
    qemu-system-x86_64 -cpu qemu64 -drive format=raw,file="$TMP/big.img" \
        -display none -no-reboot -serial file:"$TMP/serial.log" \
        -monitor unix:"$TMP/mon.sock",server,nowait &
    QPID=$!
}
regs() { (echo "info registers"; sleep 0.3) | socat - UNIX-CONNECT:"$TMP/mon.sock" 2>/dev/null | tr -d '\r' || true; }
# pmem <dirección> <largo>: vuelca la memoria física a $TMP/dump.bin.
pmem() {
    rm -f "$TMP/dump.bin"
    (echo "pmemsave $1 $2 \"$TMP/dump.bin\""; sleep 1) | socat - UNIX-CONNECT:"$TMP/mon.sock" >"$TMP/mon.out" 2>&1
    for _ in $(seq 50); do
        [ "$(wc -c < "$TMP/dump.bin" 2>/dev/null | tr -d ' ')" = "$2" ] && return 0
        sleep 0.1
    done
    fail "pmemsave no escribió $2 bytes"
}
# rip_in_halt: espera RIP en 0xffffffff80400001..3 (la etapa 2 saltó a la carga).
rip_in_halt() {
    for _ in $(seq 100); do
        sleep 0.1
        kill -0 "$QPID" 2>/dev/null || fail "qemu terminó con la carga de alto ($1)"
        [ -S "$TMP/mon.sock" ] || continue
        regs | grep -Eq 'RIP=ffffffff8040000[123]' && return 0
    done
    fail "la carga de alto no llegó a ejecutarse con el marcador $1 (RIP fuera de 0xffffffff80400001..3)"
}
# vga_text: las 25 líneas de la pantalla de texto (0xB8000, un byte de carácter
# y uno de atributo).
vga_text() {
    pmem $((0xB8000)) 4000
    od -An -v -tu1 "$TMP/dump.bin" | awk '{for (i = 1; i <= NF; i++) {if (n % 2 == 0) {c = $i; if (c < 32 || c > 126) c = 32; printf "%c", c; if (n % 160 == 158) printf "\n"} n++}}'
}

ksize=$(wc -c < "$B/kernel.bin" | tr -d ' ')
# La .bss sigue al archivo y el kernel la limpia: lo que se compara empieza en
# el siguiente múltiplo de 64 KiB después de __bss_end. El fin sale de
# scripts/kimage_end.sh, igual que en el Makefile: la .bss empieza alineada a
# 4096 después de kernel.bin y tiene `align 4096` dentro (SMF-01: sumar solo
# los res* daba 0x60FE94 con __bss_end real en 0x610EE8, y el trozo de
# 0x610000, que el kernel pone a cero, se comparaba como intacto).
lay=$(sh "$(dirname "$0")/../scripts/kimage_end.sh" "$B/kernel.bin" "$B/kernel.asm") || fail "scripts/kimage_end.sh no pudo medir la .bss de $B/kernel.asm"
bss_at=${lay% *}
kend=${lay#* }
bss=$((kend - bss_at))
OFF=$(( ((kend + 65535) / 65536) * 65536 ))
LEN=$((total - OFF))
dd if=/dev/urandom of="$TMP/pad.bin" bs=512 count="$SECT" status=none
cat "$B/kernel.bin" "$TMP/pad.bin" | head -c "$total" > "$TMP/big.bin"
[ "$(wc -c < "$TMP/big.bin" | tr -d ' ')" -eq "$total" ] || fail "big.bin no mide $total bytes"

# --- 1. kernel real + relleno hasta el tope ------------------------------------
stage2_for "$SECT" "$TMP/stage2.bin"
mkimg "$TMP/stage2.bin" "$TMP/big.bin"
start_qemu
ok=0
for _ in $(seq 200); do
    if tr -d '\r' < "$TMP/serial.log" | grep -q '^lapageria> '; then ok=1; break; fi
    kill -0 "$QPID" 2>/dev/null || fail "qemu terminó antes del prompt"
    sleep 0.1
done
[ "$ok" -eq 1 ] || fail "el kernel de $SECT sectores no llegó al prompt"
tr -d '\r' < "$TMP/serial.log" | grep -qx 'hh on text=0xffffffff80400000' || fail "falta 'hh on text=0xffffffff80400000'"
if [ "$LEN" -ge 65536 ]; then
    pmem $((0x400000 + OFF)) "$LEN"
    dd if="$TMP/big.bin" of="$TMP/want.bin" bs="$OFF" skip=1 status=none
    cmp -s "$TMP/want.bin" "$TMP/dump.bin" || fail "la memoria en 0x$(printf '%x' $((0x400000 + OFF))) no coincide con el archivo: algún trozo de 64 KiB no se copió bien"
    echo "ok   stage2 big: $SECT sectores (tope) cargados a 0x400000, el kernel real arranca y los últimos $LEN bytes ($((LEN / 65536)) trozos de 64 KiB) coinciden"
else
    echo "ok   stage2 big: kernel real de $SECT sectores (tope) arranca hasta el prompt (kernel.bin $ksize + .bss $bss: fin de imagen en el offset $kend, sin trozo intacto, la copia se compara abajo)"
fi
stop_qemu

# --- 2. carga de alto hasta el tope --------------------------------------------
printf '\372\364\353\375' > "$TMP/stub.bin"
cat "$TMP/stub.bin" "$TMP/pad.bin" | head -c "$total" > "$TMP/halt.bin"
[ "$(wc -c < "$TMP/halt.bin" | tr -d ' ')" -eq "$total" ] || fail "halt.bin no mide $total bytes"
mkimg "$TMP/stage2.bin" "$TMP/halt.bin"
start_qemu
rip_in_halt "$SECT"
pmem $((0x400000)) "$total"
cmp -s "$TMP/halt.bin" "$TMP/dump.bin" || fail "la memoria en 0x400000..0x$(printf '%x' $((0x400000 + total - 1))) no coincide con el archivo: algún trozo de 64 KiB no se copió bien ($(cmp "$TMP/halt.bin" "$TMP/dump.bin" | head -1))"
echo "ok   stage2 big: $SECT sectores (tope) de una carga de alto copiados a 0x400000, los $CHUNKS trozos de 64 KiB coinciden y RIP está en la carga"
stop_qemu

# --- 3. bordes del marcador -----------------------------------------------------
stage2_for 1 "$TMP/st1.bin"
mkimg "$TMP/st1.bin" "$TMP/halt.bin"
start_qemu
rip_in_halt 1
stop_qemu
echo "ok   stage2 marcador 1: se acepta, copia un sector y salta a la carga"

# reject <marcador> <mensaje>
reject() {
    stage2_for "$1" "$TMP/stx.bin"
    mkimg "$TMP/stx.bin" "$TMP/halt.bin"
    start_qemu
    local found=0 r
    for _ in $(seq 60); do
        sleep 0.1
        kill -0 "$QPID" 2>/dev/null || fail "marcador $1: qemu terminó (se esperaba '$2' y alto)"
        [ -S "$TMP/mon.sock" ] || continue
        if vga_text | grep -q "^$2"; then found=1; break; fi
    done
    [ "$found" -eq 1 ] || { vga_text | sed -n '1,4p'; fail "marcador $1: la pantalla no muestra '$2'"; }
    sleep 0.5
    # En modo real QEMU muestra EIP; en modo largo, RIP.
    r=$(regs | grep -oE '(RIP|EIP)=[0-9a-f]+' | head -1)
    case "$r" in
        RIP=ffffffff804*) fail "marcador $1: la etapa 2 saltó a la imagen ($r) después de '$2'" ;;
        EIP=0000[89]???) ;;
        *) fail "marcador $1: RIP $r fuera de la etapa 2 (0x8200..0x91FF)" ;;
    esac
    tr -d '\r' < "$TMP/serial.log" | grep -Eq 'lapageria> |hh on' && fail "marcador $1: hubo arranque ('lapageria> ' o 'hh on' por COM1)"
    stop_qemu
    echo "ok   stage2 marcador $1: '$2' en VGA, la etapa 2 se detiene ($r), sin prompt ni hh on"
}
reject 0 "Kernel empty!"
reject $((SECT + 1)) "Kernel size!"
reject 65535 "Kernel size!"
