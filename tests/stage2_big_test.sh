#!/usr/bin/env bash
# SG-02: la etapa 2 tiene que cargar un kernel del tamaño máximo del
# layout (2048 sectores = 1 MiB), no solo los ~470 sectores de hoy.
# Se arma una imagen aparte con build/kernel.bin seguido de bytes
# aleatorios hasta 2048 sectores, con la etapa 2 recompilada para pedir
# 2048. El kernel arranca igual (lo que está después de su .bss no lo
# toca). Con el monitor de QEMU se vuelca la memoria física después de
# kernel.bin + .bss (los trozos de 64 KiB que el kernel no toca, si
# queda alguno) y se compara con los bytes del archivo. Si un trozo no se
# copió, o cayó en otra dirección, difiere.
# VM-01: desde que kernel.bin + .bss pasan de 1 MiB - 64 KiB no queda
# trozo intacto con el kernel real. Una segunda carga (`cli; hlt; jmp`
# más bytes aleatorios hasta 2048 sectores, misma etapa 2) no escribe
# memoria: se vuelca el MiB entero (los 16 trozos) y se exige RIP en ella.
# Uso: tests/stage2_big_test.sh [dir_build]
# Necesita: qemu-system-x86_64, socat, y build/copihue/copihue (o COPIHUE=).
set -u
B=${1:-build}
COP=${COPIHUE:-$B/copihue/copihue}
SECT=2048
TMP=$(mktemp -d)
QPID=""
cleanup() {
    if [ -n "$QPID" ] && kill -0 "$QPID" 2>/dev/null; then
        echo quit | socat - UNIX-CONNECT:"$TMP/mon.sock" >/dev/null 2>&1 || true
        sleep 0.3
        kill "$QPID" 2>/dev/null || true
        wait "$QPID" 2>/dev/null || true
    fi
    rm -rf "$TMP"
}
trap cleanup EXIT
fail() { echo "FAIL (stage2 big): $*"; [ -f "$TMP/mon.out" ] && { echo "--- monitor ---"; tr -d "\r" < "$TMP/mon.out" | tail -8; }; [ -f "$TMP/serial.log" ] && tr -d '\r' < "$TMP/serial.log" | tail -20; exit 1; }

for f in "$B/kernel.bin" "$B/boot.bin" "$B/stage2.lap" "$COP"; do
    [ -e "$f" ] || fail "falta $f"
done
ksize=$(wc -c < "$B/kernel.bin" | tr -d ' ')
# La .bss sigue al archivo y el kernel la limpia: lo que se compara empieza
# más allá, en el siguiente múltiplo de 64 KiB (EX-01: los búferes de AXE2
# subieron la .bss a unos 430 KiB, así que ya no se compara desde 0xB0000
# fijo). El tamaño sale de kernel.asm, igual que en el Makefile.
bss=$(awk '/^__bss_start:/{s=1; next} /^__bss_end:/{s=0} s && /resb /{b += $NF} s && /resw /{b += $NF * 2} s && /resd /{b += $NF * 4} s && /resq /{b += $NF * 8} END{print b + 0}' "$B/kernel.asm")
OFF=$(( ((ksize + bss + 65535) / 65536) * 65536 ))
LEN=$((SECT * 512 - OFF))
# VM-01: kernel.bin + .bss ya pasan de 1 MiB - 64 KiB (553925 + 463028 bytes):
# con el kernel real no queda ningún trozo intacto que comparar. Entonces la
# copia se comprueba entera con la segunda carga de abajo (un alto mínimo que no
# escribe memoria: los 16 trozos), y el kernel real solo tiene que arrancar.
# Si algún día vuelve a sobrar un trozo, también se compara la cola.
total=$((SECT * 512))
dd if=/dev/urandom of="$TMP/pad.bin" bs=512 count=$SECT status=none
cat "$B/kernel.bin" "$TMP/pad.bin" > "$TMP/big0.bin"
# Se corta en el tamaño exacto.
head -c "$total" "$TMP/big0.bin" > "$TMP/big.bin"
[ "$(wc -c < "$TMP/big.bin" | tr -d ' ')" -eq "$total" ] || fail "big.bin no mide $total bytes"

sed 's|^    dw [0-9]*; // KERNEL_SECTORS$|    dw '"$SECT"'; // KERNEL_SECTORS|' "$B/stage2.lap" > "$TMP/stage2.lap"
grep -q "^    dw $SECT; // KERNEL_SECTORS$" "$TMP/stage2.lap" || fail "no se pudo fijar KERNEL_SECTORS=$SECT"
"$COP" --flat 0x8200 -o "$TMP/stage2.bin" "$TMP/stage2.lap" >/dev/null 2>&1 || fail "no compila stage2"
[ "$(wc -c < "$TMP/stage2.bin" | tr -d ' ')" -le 4096 ] || fail "stage2 pasa de 8 sectores"

dd if=/dev/zero of="$TMP/big.img" bs=512 count=2880 status=none
dd if="$B/boot.bin" of="$TMP/big.img" conv=notrunc status=none
dd if="$TMP/stage2.bin" of="$TMP/big.img" bs=512 seek=1 conv=notrunc status=none
dd if="$TMP/big.bin" of="$TMP/big.img" bs=512 seek=9 conv=notrunc status=none

: > "$TMP/serial.log"
qemu-system-x86_64 -cpu qemu64 -drive format=raw,file="$TMP/big.img" \
    -display none -no-reboot -serial file:"$TMP/serial.log" \
    -monitor unix:"$TMP/mon.sock",server,nowait &
QPID=$!
ok=0
for i in $(seq 200); do
    if tr -d '\r' < "$TMP/serial.log" | grep -q '^lapageria> '; then ok=1; break; fi
    kill -0 "$QPID" 2>/dev/null || fail "qemu terminó antes del prompt"
    sleep 0.1
done
[ "$ok" -eq 1 ] || fail "el kernel de $SECT sectores no llegó al prompt"
tr -d '\r' < "$TMP/serial.log" | grep -q 'Disk error' && fail "la etapa 2 informó error de disco"
tr -d '\r' < "$TMP/serial.log" | grep -qx 'hh on text=0xffffffff80400000' || fail "falta 'hh on text=0xffffffff80400000'"
if [ "$LEN" -ge 65536 ]; then
    (echo "pmemsave $((0x400000 + OFF)) $LEN \"$TMP/dump.bin\""; sleep 2) | socat - UNIX-CONNECT:"$TMP/mon.sock" >"$TMP/mon.out" 2>&1
    for i in $(seq 50); do
        [ "$(wc -c < "$TMP/dump.bin" 2>/dev/null | tr -d ' ')" = "$LEN" ] && break
        sleep 0.1
    done
    [ "$(wc -c < "$TMP/dump.bin" 2>/dev/null | tr -d ' ')" = "$LEN" ] || fail "pmemsave no escribió $LEN bytes"
    dd if="$TMP/big.bin" of="$TMP/want.bin" bs=$OFF skip=1 status=none
    cmp -s "$TMP/want.bin" "$TMP/dump.bin" || fail "la memoria en 0x$(printf '%x' $((0x400000 + OFF))) no coincide con el archivo: algún trozo de 64 KiB no se copió bien"
    echo "ok   stage2 big: $SECT sectores (1 MiB) cargados a 0x400000, arranca y los últimos $LEN bytes coinciden"
else
    echo "ok   stage2 big: kernel real de $SECT sectores (1 MiB) arranca hasta el prompt (kernel.bin + .bss = $((ksize + bss)) bytes: sin trozo intacto, la copia se compara abajo)"
fi
echo quit | socat - UNIX-CONNECT:"$TMP/mon.sock" >/dev/null 2>&1 || true
wait "$QPID" 2>/dev/null || true
QPID=""

# Segunda carga, misma etapa 2: `cli; hlt; jmp -3` (FA F4 EB FD) seguido de
# bytes aleatorios hasta $SECT sectores. No escribe memoria: el MiB entero en
# 0x400000 tiene que ser igual al archivo, y RIP tiene que estar en ese alto
# (0xFFFFFFFF80400001..3): la etapa 2 saltó a lo que copió.
printf '\372\364\353\375' > "$TMP/stub.bin"
cat "$TMP/stub.bin" "$TMP/pad.bin" | head -c "$total" > "$TMP/halt.bin"
[ "$(wc -c < "$TMP/halt.bin" | tr -d ' ')" -eq "$total" ] || fail "halt.bin no mide $total bytes"
dd if="$TMP/halt.bin" of="$TMP/big.img" bs=512 seek=9 conv=notrunc status=none
rm -f "$TMP/mon.sock" "$TMP/dump.bin"
: > "$TMP/serial.log"
qemu-system-x86_64 -cpu qemu64 -drive format=raw,file="$TMP/big.img" \
    -display none -no-reboot -serial file:"$TMP/serial.log" \
    -monitor unix:"$TMP/mon.sock",server,nowait &
QPID=$!
rip_ok=0
for i in $(seq 100); do
    sleep 0.1
    kill -0 "$QPID" 2>/dev/null || fail "qemu terminó con la carga de alto"
    [ -S "$TMP/mon.sock" ] || continue
    regs=$( (echo "info registers"; sleep 0.3) | socat - UNIX-CONNECT:"$TMP/mon.sock" 2>/dev/null | tr -d '\r' || true)
    if printf '%s\n' "$regs" | grep -Eq 'RIP=ffffffff8040000[123]'; then rip_ok=1; break; fi
done
[ "$rip_ok" -eq 1 ] || fail "la carga de alto no llegó a ejecutarse (RIP fuera de 0xffffffff80400001..3)"
(echo "pmemsave $((0x400000)) $total \"$TMP/dump.bin\""; sleep 2) | socat - UNIX-CONNECT:"$TMP/mon.sock" >"$TMP/mon.out" 2>&1
for i in $(seq 50); do
    [ "$(wc -c < "$TMP/dump.bin" 2>/dev/null | tr -d ' ')" = "$total" ] && break
    sleep 0.1
done
[ "$(wc -c < "$TMP/dump.bin" 2>/dev/null | tr -d ' ')" = "$total" ] || fail "pmemsave no escribió $total bytes"
cmp -s "$TMP/halt.bin" "$TMP/dump.bin" || fail "la memoria en 0x400000..0x4FFFFF no coincide con el archivo: algún trozo de 64 KiB no se copió bien ($(cmp "$TMP/halt.bin" "$TMP/dump.bin" | head -1))"
echo "ok   stage2 big: $SECT sectores (1 MiB) de una carga de alto copiados a 0x400000, los 16 trozos de 64 KiB coinciden y RIP está en la carga"
