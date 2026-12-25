#!/usr/bin/env bash
# IOAPIC-01: el I/O APIC de la MADT toma las IRQ externas y el 8259 queda
# enmascarado (src/kernel/copihue/ioapic.lap, docs/ioapic.md).
#
# Tres arranques:
#   BIOS        imagen de arranque + disco IDE + e1000 (-cpu qemu64, pc).
#   BIOS noacpi el mismo, con -machine pc,acpi=off: sin MADT. El kernel tiene
#               que quedar en modo pic (ioapic unavailable state=noacpi) y el
#               teclado y el PIT seguir por el 8259.
#   UEFI        OVMF con la ESP en q35. Sin firmware la prueba FALLA, salvo
#               IOAPIC01_NO_UEFI=1, que lo dice con una línea SKIP explícita.
#
# En BIOS y UEFI:
#   1. La línea de arranque `ioapic: active base=0xfec00000 id=N ver=0x..
#      max_redir=23 mode=ioapic`.
#   2. `ioapic`: active, base=0xfec00000, gsi_base=0, max_redir=23 (24
#      entradas), pic_masked=1, LINT0 enmascarado, 8259 en 0xff/0xff.
#   3. Rutas según las ISO de `acpi`: IRQ0 -> GSI de su ISO (2 en QEMU) en el
#      vector 0x20, IRQ1 -> 0x21, IRQ4 -> 0x24; polaridad y disparo los de la
#      ISO o, sin ISO, high/edge; destino = el LAPIC ID del BSP (`apic`);
#      todas sin máscara.
#   4. Teclado (sendkey) y reloj con el 8259 enmascarado: suben kbd_irqs y
#      ioapic_irqs en `irqs`, la cuenta de la ruta irq=1 y la de irq=0 a la par
#      de `ticks`; stray 0.
#   4b. El PIT va a ~100 Hz: contra el timer del LAPIC (3/4..4/3) y contra el
#      reloj del anfitrión (60..140 ticks por segundo).
#   5. `sched` (procesos de anillo 3 con PML4 propio): el EOI del LAPIC
#      conmuta de CR3 y todo sigue (sched ok, ticks suben).
#   6. `ioapic foo` da `ioapic fail 1 args` sin estado; `ioapic   ` no es un
#      argumento.
# Solo BIOS: `net` (ARP y ping por la IRQ del e1000 en el I/O APIC, `net irq
# ok`) y `net up`: la ruta de la línea PCI aparece por nivel y cuenta IRQ.
#
# Contra la base d659d66 (sin ioapic.lap) falla en el paso 1.
#
# Uso: tests/qemu_ioapic01_test.sh [imagen] [directorio-ESP]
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
trap 'stop_qemu; if [ -n "${IOAPIC01_SERIAL:-}" ]; then tr -d "\r" < "$SERIAL" > "$IOAPIC01_SERIAL" 2>/dev/null; fi; rm -rf "$TMP"' EXIT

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

# start_bios [máquina]: pc por defecto; con e1000 (red de usuario, sin puertos).
start_bios() {
    local machine=${1:-pc}
    : > "$SERIAL"; rm -f "$MON"
    # shellcheck disable=SC2086
    qemu-system-x86_64 -machine "$machine" -cpu qemu64 ${QEMU_EXTRA:-} -drive format=raw,file="$TMP/boot.img" \
        -drive file="$TMP/data.img",format=raw,if=ide,index=1 \
        -nic user,model=e1000 \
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
    rm -rf "$TMP/esp"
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
# Valor de `nombre N` en OUT (formato de `irqs` y `ticks`).
num() { printf '%s\n' "$OUT" | sed -n "s/^$1 \([0-9]*\)$/\1/p" | tail -1; }
hexval() { printf '%d' "$1"; }
# Campo de la ruta de la IRQ $1 en OUT (`ioapic route irq=N ...`).
route() { field "ioapic route irq=$1 " "$2"; }

check_boot() {
    local bl
    bl=$(tr -d '\r' < "$SERIAL" | grep -m1 '^ioapic: ')
    [ -n "$bl" ] || fail "el kernel no imprimió la línea 'ioapic: ...' al arrancar"
    printf '%s\n' "$bl" | grep -qE '^ioapic: active base=0xfec00000 id=[0-9]+ ver=0x[0-9a-f]{2} max_redir=23 mode=ioapic$' \
        || fail "línea de arranque inesperada: '$bl'"
    echo "ok   [$MODE] arranque: $bl"
}

# ISO de `acpi`: ISO_GSI[irq], ISO_FL[irq] (vacío si la IRQ no tiene ISO).
read_isos() {
    run "acpi"
    wantre "acpi state=ok src=$1 rsdp_from=($2)"
    ISO_GSI=(); ISO_FL=()
    local l irq gsi fl
    while IFS= read -r l; do
        irq=$(printf '%s\n' "$l" | sed -n 's/.* irq=\([0-9]*\) .*/\1/p')
        gsi=$(printf '%s\n' "$l" | sed -n 's/.* gsi=\([0-9]*\) .*/\1/p')
        fl=$(printf '%s\n' "$l" | sed -n 's/.* flags=\(0x[0-9a-f]*\)$/\1/p')
        ISO_GSI[$irq]=$gsi
        ISO_FL[$irq]=$(hexval "$fl")
    done < <(printf '%s\n' "$OUT" | grep '^acpi iso bus=0 ')
    [ -n "${ISO_GSI[0]:-}" ] || fail "la MADT de QEMU no trae la ISO de IRQ0 (acpi: $(flat))"
    run "apic"
    LAPIC_ID=$(field 'apic id=' id)
    [ -n "$LAPIC_ID" ] || fail "apic no dio el id del LAPIC"
}

# Ruta de la IRQ $1 en el vector $2, contra su ISO (o ISA por defecto).
check_route() {
    local irq=$1 vec=$2
    local gsi=$irq pol=high trig=edge src=default fl
    if [ -n "${ISO_GSI[$irq]:-}" ]; then
        gsi=${ISO_GSI[$irq]}
        fl=${ISO_FL[$irq]}
        src=iso
        [ $((fl & 3)) -eq 3 ] && pol=low
        [ $(((fl >> 2) & 3)) -eq 3 ] && trig=level
    fi
    wantre "ioapic route irq=$irq gsi=$gsi vec=$vec pol=$pol trig=$trig dest=$LAPIC_ID masked=0 src=$src count=[0-9]+"
    echo "ok   [$MODE] IRQ$irq -> GSI $gsi -> vector $vec ($pol/$trig, $src, LAPIC $LAPIC_ID, sin máscara)"
}

check_ioapic() {
    run "ioapic"
    wantre 'ioapic active base=0xfec00000 id=[0-9]+ ver=0x[0-9a-f]{2} gsi_base=0 max_redir=23 pic_masked=1 mode=ioapic'
    wantre "ioapic madt_id=[0-9]+ entries=24 isos=[0-9]+ dest=$LAPIC_ID lint0=masked pic=0xff/0xff"
    local ver
    ver=$(hexval "$(field 'ioapic active ' ver)")
    [ "$ver" -ge $((0x11)) ] || fail "versión del I/O APIC $(printf '0x%x' "$ver") (< 0x11)"
    echo "ok   [$MODE] ioapic active base=0xfec00000 ver=$(printf '0x%02x' "$ver") gsi_base=0 max_redir=23 (24 entradas), pic_masked=1 (0xff/0xff), LINT0 enmascarado"
    [ "${ISO_GSI[0]}" = 2 ] || echo "nota [$MODE] la ISO de IRQ0 va al GSI ${ISO_GSI[0]} (no 2)"
    check_route 0 0x20
    check_route 1 0x21
    check_route 4 0x24
}

check_counts() {
    local k1 k2 c1 c2 t1 t2 i1 i2 p1 p2 kc1 kc2 st
    run "irqs"
    k1=$(num kbd_irqs); i1=$(num ioapic_irqs)
    [ -n "$i1" ] || fail "irqs no tiene ioapic_irqs"
    run "ioapic"
    c1=$(route 1 count); p1=$(route 0 count); t1=$(field 'ioapic irqs=' pit_ticks)
    run "spin 50" 60
    run "echo teclado-ioapic"
    want "teclado-ioapic"
    run "ioapic"
    c2=$(route 1 count); p2=$(route 0 count); t2=$(field 'ioapic irqs=' pit_ticks)
    st=$(field 'ioapic irqs=' stray)
    run "irqs"
    k2=$(num kbd_irqs); i2=$(num ioapic_irqs)
    want "kbd_lost 0"
    [ "$k2" -gt "$k1" ] || fail "kbd_irqs no subió ($k1 -> $k2)"
    [ "$c2" -gt "$c1" ] || fail "la ruta irq=1 no contó IRQ del teclado ($c1 -> $c2)"
    [ $((t2 - t1)) -ge 50 ] || fail "el PIT subió $((t2 - t1)) ticks en spin 50"
    local dp=$((p2 - p1)) dt=$((t2 - t1))
    [ "$dp" -ge $((dt - 2)) ] && [ "$dp" -le $((dt + 2)) ] || fail "irq=0 contó $dp con ticks +$dt: el PIT no entra por el I/O APIC"
    [ "$i2" -gt "$i1" ] || fail "ioapic_irqs no subió ($i1 -> $i2)"
    [ "$st" -eq 0 ] || fail "stray=$st"
    echo "ok   [$MODE] con el 8259 enmascarado: kbd_irqs $k1 -> $k2, ruta irq=1 $c1 -> $c2, irq=0 +$dp con ticks +$dt, ioapic_irqs $i1 -> $i2, stray 0"
}

# El PIT por el I/O APIC a 100 Hz: contra el timer del LAPIC (calibrado contra
# el PIT antes del cambio, en el 8259) y contra el reloj del anfitrión. Con el
# PIT en onda cuadrada el GSI 2 de QEMU entregaba 200 Hz y los plazos de
# httpd vencían a la mitad.
check_rate() {
    local l1 l2 t1 t2 w0 w1 dl dt dw
    run "ioapic"
    l1=$(field 'ioapic irqs=' lapic_ticks); t1=$(field 'ioapic irqs=' pit_ticks); w0=$(date +%s)
    sleep 6
    run "ioapic"
    l2=$(field 'ioapic irqs=' lapic_ticks); t2=$(field 'ioapic irqs=' pit_ticks); w1=$(date +%s)
    dl=$((l2 - l1)); dt=$((t2 - t1)); dw=$((w1 - w0))
    [ "$dl" -gt 0 ] || fail "lapic_ticks no subió ($l1 -> $l2)"
    [ $((4 * dt)) -ge $((3 * dl)) ] && [ $((3 * dt)) -le $((4 * dl)) ] \
        || fail "el PIT subió $dt con el timer del LAPIC en $dl: no va a 100 Hz por el I/O APIC"
    [ "$dt" -ge $((60 * dw)) ] && [ "$dt" -le $((140 * dw)) ] \
        || fail "el PIT subió $dt ticks en $dw s de reloj: no va a ~100 Hz"
    echo "ok   [$MODE] PIT por el I/O APIC a ~100 Hz: +$dt ticks con lapic +$dl y $dw s de reloj"
}

check_ring3() {
    local t1 t2 p1 p2
    run "ioapic"
    p1=$(route 0 count); t1=$(field 'ioapic irqs=' pit_ticks)
    run "sched" 120
    want "sched ok"
    run "ioapic"
    p2=$(route 0 count); t2=$(field 'ioapic irqs=' pit_ticks)
    wantre 'ioapic active base=0xfec00000 .* pic_masked=1 mode=ioapic'
    [ "$t2" -gt "$t1" ] && [ "$p2" -gt "$p1" ] || fail "sched: ticks $t1 -> $t2, irq=0 $p1 -> $p2"
    echo "ok   [$MODE] sched (anillo 3, PML4 propio): sched ok, irq=0 $p1 -> $p2 con EOI del LAPIC (alias alto, sin conmutar CR3) desde otro PML4"
}

check_args() {
    run "ioapic foo"
    want "ioapic fail 1 args"
    nothave "ioapic active"
    nothave "ioapic route"
    run "ioapic   "
    wantre 'ioapic active base=0xfec00000 .*'
    nothave "ioapic fail"
    echo "ok   [$MODE] 'ioapic foo' da 'ioapic fail 1 args' sin estado; 'ioapic   ' (solo espacios) no es un argumento"
}

check_net() {
    run "net" 60
    want "net irq ok"
    want "net ping ok"
    run "net up" 60
    want "net up ok"
    run "net stat"
    local line
    line=$(printf '%s\n' "$OUT" | sed -n 's/^net on 1 irq \([0-9]*\) irqs .*/\1/p' | tail -1)
    [ -n "$line" ] && [ "$line" -gt 0 ] || fail "net stat sin línea de IRQ ($(flat))"
    run "ioapic"
    local gsi pol=low trig=level src=default fl vec cnt
    gsi=$line
    if [ -n "${ISO_GSI[$line]:-}" ]; then
        gsi=${ISO_GSI[$line]}; fl=${ISO_FL[$line]}; src=iso; pol=high; trig=edge
        [ $((fl & 3)) -eq 3 ] && pol=low
        [ $(((fl >> 2) & 3)) -eq 3 ] && trig=level
    fi
    vec=$(printf '0x%02x' $((0x20 + line)))
    wantre "ioapic route irq=$line gsi=$gsi vec=$vec pol=$pol trig=$trig dest=$LAPIC_ID masked=0 src=$src count=[0-9]+"
    cnt=$(route "$line" count)
    [ "$cnt" -gt 0 ] || fail "la ruta del e1000 (irq=$line) no contó IRQ"
    run "net down" 30
    run "ioapic"
    nothave "ioapic route irq=$line "
    echo "ok   [$MODE] e1000: net irq ok por IRQ$line -> GSI $gsi -> $vec ($pol/$trig, $src), $cnt IRQ; net down quita la ruta"
}

suite() {
    check_boot
    read_isos "$1" "$2"
    check_ioapic
    check_counts
    check_rate
    check_args
    check_ring3
}

check_fallback() {
    local bl t1 t2 k1 k2
    bl=$(tr -d '\r' < "$SERIAL" | grep -m1 '^ioapic: ')
    [ "$bl" = "ioapic: unavailable (noacpi) mode=pic" ] || fail "línea de arranque sin ACPI: '$bl'"
    run "ioapic"
    want "ioapic unavailable state=noacpi mode=pic pic_masked=0"
    nothave "ioapic active"
    nothave "ioapic route"
    run "ticks"; t1=$(num ticks)
    run "irqs"; k1=$(num kbd_irqs)
    want "ioapic_irqs 0"
    run "spin 20" 60
    run "ticks"; t2=$(num ticks)
    run "irqs"; k2=$(num kbd_irqs)
    want "ioapic_irqs 0"
    [ "$t2" -gt "$t1" ] && [ "$k2" -gt "$k1" ] || fail "modo pic: ticks $t1 -> $t2, kbd_irqs $k1 -> $k2"
    run "net" 60
    want "net irq ok"
    run "ioapic foo"
    want "ioapic fail 1 args"
    echo "ok   [$MODE] sin MADT: '$bl', ioapic state=noacpi mode=pic, PIT ($t1 -> $t2), teclado ($k1 -> $k2) y net irq ok por el 8259, ioapic_irqs 0"
}

MODE=bios
start_bios
suite bios "ebda|rom"
check_net
stop_qemu

MODE=bios-noacpi
start_bios pc,acpi=off
check_fallback
stop_qemu

MODE=uefi
if [ -z "${OVMF_CODE:-}" ] && [ -z "${OVMF_BIOS:-}" ]; then
    if [ "${IOAPIC01_NO_UEFI:-0}" = 1 ]; then
        echo "SKIP [uefi] IOAPIC01_NO_UEFI=1 y no hay OVMF_CODE/OVMF_BIOS: el kernel NO se arrancó por UEFI"
        echo "PASS qemu_ioapic01_test (solo BIOS)"
        exit 0
    fi
    fail "no hay firmware UEFI (OVMF_CODE/OVMF_BIOS); IOAPIC01_NO_UEFI=1 para correr solo BIOS"
fi
[ -f "$ESP/EFI/BOOT/BOOTX64.EFI" ] || fail "no hay $ESP/EFI/BOOT/BOOTX64.EFI (make uefi-image)"
[ -f "$ESP/kernel.bin" ] || fail "no hay $ESP/kernel.bin (make uefi-image)"
start_uefi
suite uefi bootinfo
stop_qemu
echo "PASS qemu_ioapic01_test (BIOS, BIOS sin ACPI y UEFI)"
