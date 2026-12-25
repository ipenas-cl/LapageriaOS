#!/usr/bin/env bash
# APIC-01: Local APIC (xAPIC), timer del LAPIC calibrado contra el PIT y el
# comando `apic` (src/kernel/copihue/apic.lap, docs/apic.md).
#
# Dos arranques, el mismo guion en cada uno:
#   BIOS  imagen de arranque + disco de datos IDE (-cpu qemu64), como las demás.
#   UEFI  OVMF (OVMF_CODE [+ OVMF_VARS] u OVMF_BIOS) con la ESP en q35. Sin
#         firmware la prueba FALLA (no se da por buena sin arrancar por UEFI),
#         salvo APIC01_NO_UEFI=1, que lo dice con una línea SKIP explícita.
#
# En cada arranque:
#   1. La línea de arranque `apic: lapic active base=0x... id=N init_cnt=N`.
#   2. `apic`: state=active; base = la página de IA32_APIC_BASE (msr & ~0xFFF,
#      con los bits 8 BSP y 11 habilitado en el MSR, y 0xfee00000 en QEMU); id
#      numérico e igual al de arranque; versión de xAPIC (0x10..0x15) y maxlvt
#      >= 3; SVR con el bit 8 (APIC Software Enable) y el vector espurio 0xff;
#      LVT timer = 0x00020040 (periódico, vector 0x40, sin máscara);
#      init_cnt > 0 e igual a cal_elapsed / cal_ticks.
#   3. `spin 50` y otra vez `apic`: lapic_ticks subió (interrupciones reales
#      del vector 0x40) y al ritmo del PIT (entre 1/2 y 2 veces lo que subió
#      pit_ticks), spurious sigue en 0.
#   4. `apic foo` da `apic fail 1 args` y nada del estado; `apic` con espacios
#      al final no es un argumento.
#   5. `irqs` sigue con kbd_irqs/kbd_chars/kbd_lost 0 y agrega lapic_ticks; el
#      teclado (8259) y el PIT (`ticks`) siguen andando con el LAPIC prendido.
#   6. `sched` (dos procesos de anillo 3 con PML4 propio, sin LAPIC_VA): el
#      timer del LAPIC sigue (user > 0: ticks en anillo 3; cr3sw > 0: el
#      manejador conmutó a CR3 0x1000 para el EOI y volvió) y `sched ok`.
#
# Uso: tests/qemu_apic01_test.sh [imagen] [directorio-ESP]
# Necesita qemu-system-x86_64 y socat; para UEFI, OVMF/EDK2.
set -u
IMAGE=${1:-build/lapageriaos.img}
ESP=${2:-build/uefi/esp}
SOCAT=$(command -v socat) || { echo "FAIL: falta socat"; exit 1; }
[ -f "$IMAGE" ] || { echo "FAIL: no hay imagen $IMAGE"; exit 1; }
TMP=$(mktemp -d); MON=$TMP/mon.sock; SERIAL=$TMP/serial.log
QPID=""
OUT=""
MODE=""
cp "$IMAGE" "$TMP/boot.img"
dd if=/dev/zero of="$TMP/data.img" bs=512 count=2048 status=none

stop_qemu() {
    if [ -n "${QPID:-}" ] && kill -0 "$QPID" 2>/dev/null; then
        echo quit | "$SOCAT" - UNIX-CONNECT:"$MON" >/dev/null 2>&1 || true
        local i
        for i in $(seq 100); do
            kill -0 "$QPID" 2>/dev/null || break
            sleep 0.1
        done
        kill "$QPID" 2>/dev/null || true
    fi
    [ -n "${QPID:-}" ] && wait "$QPID" 2>/dev/null
    QPID=""
}
trap 'stop_qemu; if [ -n "${APIC01_SERIAL:-}" ]; then tr -d "\r" < "$SERIAL" > "$APIC01_SERIAL" 2>/dev/null; fi; rm -rf "$TMP"' EXIT

fail() {
    echo "FAIL: [$MODE] $*"
    echo "--- serial (últimas 40 líneas) ---"
    tr -d '\r' < "$SERIAL" 2>/dev/null | tail -40 || true
    exit 1
}

prompts() { grep -c "lapageria> " "$SERIAL" 2>/dev/null || true; }

wait_prompt() {
    local i
    for i in $(seq 1 "$1"); do
        [ "$(prompts)" -ge 1 ] && return 0
        kill -0 "$QPID" 2>/dev/null || fail "qemu terminó antes del prompt"
        sleep 0.1
    done
    fail "no apareció el prompt del shell"
}

start_bios() {
    : > "$SERIAL"; rm -f "$MON"
    # shellcheck disable=SC2086
    qemu-system-x86_64 -cpu qemu64 ${QEMU_EXTRA:-} -drive format=raw,file="$TMP/boot.img" \
        -drive file="$TMP/data.img",format=raw,if=ide,index=1 \
        -display none -no-reboot \
        -serial file:"$SERIAL" -monitor unix:"$MON",server,nowait &
    QPID=$!
    wait_prompt 1200
}

start_uefi() {
    local fw=()
    if [ -n "${OVMF_CODE:-}" ]; then
        [ -f "$OVMF_CODE" ] || fail "no existe OVMF_CODE=$OVMF_CODE"
        fw=(-drive "if=pflash,format=raw,unit=0,readonly=on,file=$OVMF_CODE")
        if [ -n "${OVMF_VARS:-}" ]; then
            [ -f "$OVMF_VARS" ] || fail "no existe OVMF_VARS=$OVMF_VARS"
            cp "$OVMF_VARS" "$TMP/vars.fd"
            fw+=(-drive "if=pflash,format=raw,unit=1,file=$TMP/vars.fd")
        fi
    else
        [ -f "$OVMF_BIOS" ] || fail "no existe OVMF_BIOS=$OVMF_BIOS"
        fw=(-bios "$OVMF_BIOS")
    fi
    # OVMF escribe NvVars en una ESP vvfat rw: una copia, no la del build.
    cp -R "$ESP" "$TMP/esp"
    : > "$SERIAL"; rm -f "$MON"
    # shellcheck disable=SC2086
    qemu-system-x86_64 -machine q35 -m 256 "${fw[@]}" ${QEMU_EXTRA:-} \
        -drive "format=raw,file=fat:rw:$TMP/esp" -net none \
        -display none -no-reboot -serial "file:$SERIAL" \
        -monitor unix:"$MON",server,nowait &
    QPID=$!
    wait_prompt "${UEFI_WAIT:-1800}"
}

# send <sendkey...>: reintenta solo un connect() rechazado (tests/qemu_mon.sh).
send() {
    local seq="" k i err
    for k in "$@"; do seq="${seq}sendkey $k"$'\n'; done
    for i in $(seq 100); do
        if err=$(printf '%s' "$seq" | "$SOCAT" -t 0.3 - UNIX-CONNECT:"$MON" 2>&1 >/dev/null); then
            return 0
        fi
        case "$err" in
            *"connect("*) sleep 0.05 ;;
            *) break ;;
        esac
    done
    fail "monitor de QEMU: no se entregó '$*': $err"
}

# run <texto> [tope s]: teclea la línea y espera el prompt siguiente. OUT es
# lo que salió desde antes de las teclas.
run() {
    local s=$1 cap=${2:-30} i c before off keys=()
    for ((i = 0; i < ${#s}; i++)); do
        c=${s:i:1}
        case "$c" in " ") keys+=(spc) ;; "-") keys+=(minus) ;; *) keys+=("$c") ;; esac
    done
    before=$(prompts)
    off=$(wc -c < "$SERIAL" | tr -d ' ')
    send "${keys[@]}" ret
    for ((i = 0; i < cap * 20; i++)); do
        if [ "$(prompts)" -gt "$before" ]; then
            OUT=$(tail -c +$((off + 1)) "$SERIAL" | tr -d '\r')
            return 0
        fi
        kill -0 "$QPID" 2>/dev/null || fail "qemu terminó durante '$s'"
        sleep 0.05
    done
    OUT=$(tail -c +$((off + 1)) "$SERIAL" | tr -d '\r')
    fail "sin prompt (tope ${cap}s) tras '$s'"
}

flat() { printf '%s' "$OUT" | tr '\n' '|' | tr -d '\010'; }
want() { printf '%s\n' "$OUT" | grep -qxF -- "$1" || fail "falta la línea '$1' ($(flat))"; }
wantre() { printf '%s\n' "$OUT" | grep -qxE -- "$1" || fail "ninguna línea como /$1/ ($(flat))"; }
nothave() { if printf '%s\n' "$OUT" | grep -qF -- "$1"; then fail "no debía salir '$1' ($(flat))"; fi; return 0; }
# Campo k=v de la primera línea de OUT que empieza con $1.
field() { printf '%s\n' "$OUT" | grep -m1 "^$1" | tr ' ' '\n' | sed -n "s/^$2=//p"; }
hexval() { printf '%d' "$1"; }

check_boot() {
    local bl
    bl=$(tr -d '\r' < "$SERIAL" | grep -m1 '^apic: ')
    [ -n "$bl" ] || fail "el kernel no imprimió la línea 'apic: ...' al arrancar"
    printf '%s\n' "$bl" | grep -qE '^apic: lapic active base=0x[0-9a-f]{8} id=[0-9]+ init_cnt=[1-9][0-9]*$' \
        || fail "línea de arranque inesperada: '$bl'"
    BOOT_ID=$(printf '%s\n' "$bl" | sed -n 's/.* id=\([0-9]*\) .*/\1/p')
    echo "ok   [$MODE] arranque: $bl"
}

check_apic() {
    run "apic"
    want "apic state=active"
    wantre 'apic base=0x[0-9a-f]{8} msr=0x[0-9a-f]{8}'
    wantre 'apic id=[0-9]+ version=0x[0-9a-f]{8} maxlvt=[0-9]+'
    wantre 'apic svr=0x[0-9a-f]{8} lvt_timer=0x[0-9a-f]{8} cur=[0-9]+'
    wantre 'apic init_cnt=[0-9]+ cal_ticks=[0-9]+ cal_elapsed=[0-9]+'
    wantre 'apic lapic_ticks=[0-9]+ spurious=[0-9]+ user=[0-9]+ cr3sw=[0-9]+ pit_ticks=[0-9]+'
    local base msr id ver maxlvt svr lvt cnt calt cale
    base=$(hexval "$(field 'apic base=' base)")
    msr=$(hexval "$(field 'apic base=' msr)")
    id=$(field 'apic id=' id)
    ver=$(hexval "$(field 'apic id=' version)")
    maxlvt=$(field 'apic id=' maxlvt)
    svr=$(hexval "$(field 'apic svr=' svr)")
    lvt=$(field 'apic svr=' lvt_timer)
    cnt=$(field 'apic init_cnt=' init_cnt)
    calt=$(field 'apic init_cnt=' cal_ticks)
    cale=$(field 'apic init_cnt=' cal_elapsed)
    [ $((msr & 0x800)) -ne 0 ] || fail "IA32_APIC_BASE sin el bit 11 (habilitado): msr=$msr"
    [ $((msr & 0x400)) -eq 0 ] || fail "IA32_APIC_BASE en x2APIC: msr=$msr"
    [ "$base" -eq $((msr & ~0xFFF)) ] || fail "base=$base no es la página del MSR ($msr)"
    [ "$base" -eq $((0xFEE00000)) ] || fail "base=$(printf '0x%x' "$base"), en QEMU se esperaba 0xfee00000"
    echo "ok   [$MODE] base física 0xfee00000 = IA32_APIC_BASE & ~0xfff (msr=$(printf '0x%x' "$msr"): BSP y habilitado, sin x2APIC)"
    [ "$id" = "$BOOT_ID" ] || fail "id=$id no es el del arranque ($BOOT_ID)"
    [ "$ver" -ge $((0x10)) ] && [ "$ver" -le $((0x15)) ] || fail "versión $(printf '0x%x' "$ver") no es de un xAPIC (0x10..0x15)"
    [ "$maxlvt" -ge 3 ] || fail "maxlvt=$maxlvt (< 3)"
    echo "ok   [$MODE] APIC ID $id, versión $(printf '0x%02x' "$ver"), max LVT $maxlvt"
    [ $((svr & 0x100)) -ne 0 ] || fail "SVR sin el bit 8 (software enable): $(printf '0x%x' "$svr")"
    [ $((svr & 0xFF)) -eq $((0xFF)) ] || fail "SVR sin el vector espurio 0xff: $(printf '0x%x' "$svr")"
    [ "$lvt" = "0x00020040" ] || fail "LVT timer=$lvt, se esperaba 0x00020040 (periódico, vector 0x40)"
    echo "ok   [$MODE] SVR=$(printf '0x%08x' "$svr") (bit 8 y espurio 0xff), LVT timer=$lvt (periódico, vector 0x40)"
    [ "$cnt" -gt 0 ] || fail "init_cnt=$cnt"
    [ "$calt" -gt 0 ] && [ "$cnt" -eq $((cale / calt)) ] || fail "init_cnt=$cnt no es cal_elapsed/cal_ticks ($cale/$calt)"
    echo "ok   [$MODE] calibrado contra el PIT: $cale cuentas en $calt ticks, init_cnt=$cnt por 10 ms"
}

check_ticks() {
    run "apic"
    local l1 p1 l2 p2 s2 dl dp
    l1=$(field 'apic lapic_ticks=' lapic_ticks)
    p1=$(field 'apic lapic_ticks=' pit_ticks)
    run "spin 50" 60
    run "apic"
    l2=$(field 'apic lapic_ticks=' lapic_ticks)
    p2=$(field 'apic lapic_ticks=' pit_ticks)
    s2=$(field 'apic lapic_ticks=' spurious)
    dl=$((l2 - l1)); dp=$((p2 - p1))
    [ "$dp" -ge 50 ] || fail "el PIT subió $dp ticks en spin 50"
    [ "$dl" -gt 0 ] || fail "lapic_ticks no subió ($l1 -> $l2): el timer del LAPIC no interrumpe"
    [ $((2 * dl)) -ge "$dp" ] && [ "$dl" -le $((2 * dp)) ] \
        || fail "lapic_ticks subió $dl con el PIT en $dp: no va a 100 Hz"
    [ "$s2" -eq 0 ] || fail "spurious=$s2"
    echo "ok   [$MODE] lapic_ticks $l1 -> $l2 (+$dl) con pit_ticks $p1 -> $p2 (+$dp): interrupciones reales del vector 0x40 a ~100 Hz, spurious 0"
}

check_args() {
    run "apic foo"
    want "apic fail 1 args"
    nothave "apic state="
    run "apic   "
    want "apic state=active"
    nothave "apic fail"
    echo "ok   [$MODE] 'apic foo' da 'apic fail 1 args' sin estado; 'apic   ' (solo espacios) no es un argumento"
}

check_irqs() {
    local t1 t2 lt
    run "ticks"
    t1=$(printf '%s\n' "$OUT" | sed -n 's/^ticks \([0-9]*\)$/\1/p')
    run "irqs"
    wantre 'kbd_irqs [0-9]+'
    wantre 'kbd_chars [0-9]+'
    want "kbd_lost 0"
    wantre 'lapic_ticks [1-9][0-9]*'
    lt=$(printf '%s\n' "$OUT" | sed -n 's/^lapic_ticks \([0-9]*\)$/\1/p')
    run "ticks"
    t2=$(printf '%s\n' "$OUT" | sed -n 's/^ticks \([0-9]*\)$/\1/p')
    [ -n "$t1" ] && [ -n "$t2" ] && [ "$t2" -gt "$t1" ] || fail "el PIT no avanza con el LAPIC prendido ($t1 -> $t2)"
    run "echo kbd-ok"
    want "kbd-ok"
    echo "ok   [$MODE] irqs: kbd_lost 0 y lapic_ticks $lt; PIT ($t1 -> $t2) y teclado por el 8259 siguen andando"
}

check_ring3() {
    local l1 l2 u2 c2 s2
    run "apic"
    l1=$(field 'apic lapic_ticks=' lapic_ticks)
    run "sched" 120
    want "sched ok"
    run "apic"
    l2=$(field 'apic lapic_ticks=' lapic_ticks)
    u2=$(field 'apic lapic_ticks=' user)
    c2=$(field 'apic lapic_ticks=' cr3sw)
    s2=$(field 'apic lapic_ticks=' spurious)
    [ "$l2" -gt "$l1" ] || fail "lapic_ticks no subió durante sched ($l1 -> $l2)"
    [ "$u2" -gt 0 ] || fail "ningún tick del LAPIC llegó en anillo 3 durante sched (user=$u2)"
    [ "$c2" -gt 0 ] || fail "ningún tick del LAPIC encontró el CR3 de un proceso (cr3sw=$c2)"
    [ "$s2" -eq 0 ] || fail "spurious=$s2"
    echo "ok   [$MODE] sched (dos procesos de anillo 3, PML4 propio): lapic_ticks $l1 -> $l2, user=$u2, cr3sw=$c2 (EOI con CR3 0x1000 y vuelta), sched ok"
}

suite() {
    check_boot
    check_apic
    check_ticks
    check_args
    check_irqs
    check_ring3
    stop_qemu
}

MODE=bios
start_bios
suite

MODE=uefi
if [ -z "${OVMF_CODE:-}" ] && [ -z "${OVMF_BIOS:-}" ]; then
    if [ "${APIC01_NO_UEFI:-0}" = 1 ]; then
        echo "SKIP [uefi] APIC01_NO_UEFI=1 y no hay OVMF_CODE/OVMF_BIOS: el kernel NO se arrancó por UEFI"
        echo "PASS qemu_apic01_test (solo BIOS)"
        exit 0
    fi
    fail "no hay firmware UEFI (OVMF_CODE/OVMF_BIOS); APIC01_NO_UEFI=1 para correr solo BIOS"
fi
[ -f "$ESP/EFI/BOOT/BOOTX64.EFI" ] || fail "no hay $ESP/EFI/BOOT/BOOTX64.EFI (make uefi-image)"
[ -f "$ESP/kernel.bin" ] || fail "no hay $ESP/kernel.bin (make uefi-image)"
start_uefi
suite
echo "PASS qemu_apic01_test (BIOS y UEFI)"
