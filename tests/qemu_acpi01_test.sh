#!/usr/bin/env bash
# ACPI-01: RSDP, RSDT/XSDT y MADT ('APIC') por BIOS y por UEFI, y el comando
# `acpi` (src/kernel/copihue/acpi.lap, docs/acpi.md).
#
# Tres arranques:
#   bios1  imagen de arranque + disco de datos IDE, -cpu qemu64 -smp 1.
#   bios2  lo mismo con -smp 2.
#   uefi2  OVMF (OVMF_CODE [+ OVMF_VARS] u OVMF_BIOS) con la ESP en q35, -smp 2.
#          Sin firmware la prueba FALLA (no se da por buena sin arrancar por
#          UEFI), salvo ACPI01_NO_UEFI=1, que lo dice con una línea SKIP.
#
# En cada arranque:
#   1. La línea de arranque `acpi: ok src=<bios|uefi> rev=N cpus=N ioapics=N isos=N`.
#   2. `acpi`: state=ok con el origen; RSDP alineado a 16 en la EBDA o en
#      0xE0000..0xFFFFF (BIOS) o el que el cargador encontró por el GUID de
#      ACPI 2.0 y dejó en el bootinfo (UEFI: rsdp_from=bootinfo, la misma
#      dirección que imprime `uefi: acpi rsdp=`); RSDT (rev 0) o XSDT (rev >= 2);
#      OEM; MADT con lapic=0xfee00000 (= la base de `apic`) y PCAT_COMPAT.
#   3. CPUs: 1 con -smp 1 y 2 con -smp 2 (apic_id 0 y 1), todas enabled; el
#      I/O APIC en 0xfec00000 con gsi_base=0; los ISO con IRQ 0 -> GSI 2.
#   4. `acpi foo` da `acpi fail 1 args` y nada del estado; `acpi   ` (solo
#      espacios) no es un argumento.
#   5. `acpitest`: el parser contra tablas armadas en memoria con checksum
#      malo, firma mala, length corto/largo, subentradas de length 0/1, más
#      allá del fin o bajo el mínimo de su tipo, un byte suelto, RSDP con
#      checksum de 20 bytes o extendido malo, RSDT sin MADT o con una entrada
#      nula, sin raíz y mapeos fuera de rango: cada caso da su propio estado y
#      su estructura. Después re-parsea las tablas reales y `acpi` da lo mismo
#      que antes.
#
# Uso: tests/qemu_acpi01_test.sh [imagen] [directorio-ESP]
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
trap 'stop_qemu; if [ -n "${ACPI01_SERIAL:-}" ]; then tr -d "\r" < "$SERIAL" > "$ACPI01_SERIAL" 2>/dev/null; fi; rm -rf "$TMP"' EXIT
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

# start_bios <smp>
start_bios() {
    cp "$IMAGE" "$TMP/boot.img"
    : > "$SERIAL"; rm -f "$MON"
    # shellcheck disable=SC2086
    qemu-system-x86_64 -cpu qemu64 -smp "$1" ${QEMU_EXTRA:-} -drive format=raw,file="$TMP/boot.img" \
        -drive file="$TMP/data.img",format=raw,if=ide,index=1 \
        -display none -no-reboot \
        -serial file:"$SERIAL" -monitor unix:"$MON",server,nowait &
    QPID=$!
    wait_prompt 1200
}

# start_uefi <smp>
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
    rm -rf "$TMP/esp"
    cp -R "$ESP" "$TMP/esp"
    : > "$SERIAL"; rm -f "$MON"
    # shellcheck disable=SC2086
    qemu-system-x86_64 -machine q35 -m 256 -smp "$1" "${fw[@]}" ${QEMU_EXTRA:-} \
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
count() { printf '%s\n' "$OUT" | grep -cE -- "$1" || true; }

# check_boot <src> <cpus>
check_boot() {
    local bl
    bl=$(tr -d '\r' < "$SERIAL" | grep -m1 '^acpi: ')
    [ -n "$bl" ] || fail "el kernel no imprimió la línea 'acpi: ...' al arrancar"
    printf '%s\n' "$bl" | grep -qE "^acpi: ok src=$1 rev=[0-9]+ cpus=$2 ioapics=1 isos=[1-9][0-9]*\$" \
        || fail "línea de arranque inesperada: '$bl'"
    echo "ok   [$MODE] arranque: $bl"
}

# check_acpi <src> <cpus>
check_acpi() {
    local src=$1 n=$2 from rsdp rev oem root rsdt xsdt ent lapic flags pcat len base k
    run "apic"
    base=$(field 'apic base=' base)
    run "acpi"
    ACPI_OUT=$OUT
    wantre "acpi state=ok src=$src rsdp_from=(ebda|rom|bootinfo)"
    wantre 'acpi rsdp=0x[0-9a-f]{8,16} rev=[0-9]+ oem=[!-~]+( guid=acpi(20|10))?'
    wantre 'acpi root=(rsdt|xsdt) rsdt=0x[0-9a-f]{8} xsdt=0x[0-9a-f]{8,16} entries=[1-9][0-9]*'
    wantre 'acpi madt=0x[0-9a-f]{8,16} len=[0-9]+ lapic=0x[0-9a-f]{8} flags=0x[0-9a-f]{8} pcat_compat=[01] other=[0-9]+'
    from=$(field 'acpi state=' rsdp_from)
    rsdp=$(field 'acpi rsdp=' rsdp)
    rev=$(field 'acpi rsdp=' rev)
    oem=$(field 'acpi rsdp=' oem)
    root=$(field 'acpi root=' root)
    rsdt=$(field 'acpi root=' rsdt)
    xsdt=$(field 'acpi root=' xsdt)
    ent=$(field 'acpi root=' entries)
    lapic=$(field 'acpi madt=' lapic)
    flags=$(field 'acpi madt=' flags)
    pcat=$(field 'acpi madt=' pcat_compat)
    len=$(field 'acpi madt=' len)
    if [ "$src" = bios ]; then
        [ "$from" = ebda ] || [ "$from" = rom ] || fail "rsdp_from=$from por BIOS"
        [ $((rsdp & 15)) -eq 0 ] || fail "RSDP $rsdp sin alinear a 16"
        if [ "$from" = rom ]; then
            [ $((rsdp)) -ge $((0xE0000)) ] && [ $((rsdp)) -le $((0xFFFF0)) ] || fail "RSDP $rsdp fuera de 0xE0000..0xFFFFF"
        else
            [ $((rsdp)) -lt $((0xA0000)) ] || fail "RSDP $rsdp de la EBDA sobre 0xA0000"
        fi
        echo "ok   [$MODE] RSDP $rsdp (alineado a 16, $from) rev=$rev oem=$oem"
    else
        [ "$from" = bootinfo ] || fail "rsdp_from=$from por UEFI (se esperaba bootinfo)"
        local ul
        ul=$(tr -d '\r' < "$SERIAL" | sed -n 's/^uefi: acpi rsdp=\(0x[0-9a-f]*\) guid=acpi20$/\1/p' | head -1)
        [ -n "$ul" ] || fail "el cargador no imprimió 'uefi: acpi rsdp=0x... guid=acpi20'"
        [ $((ul)) -eq $((rsdp)) ] || fail "el kernel usó RSDP $rsdp y el cargador dio $ul"
        want_guid=$(field 'acpi rsdp=' guid)
        [ "$want_guid" = acpi20 ] || fail "guid=$want_guid (se esperaba acpi20)"
        echo "ok   [$MODE] RSDP $rsdp recibido del cargador por el bootinfo (GUID ACPI 2.0), rev=$rev oem=$oem"
    fi
    if [ "$rev" -ge 2 ] && [ $((xsdt)) -ne 0 ]; then
        [ "$root" = xsdt ] || fail "rev=$rev con XSDT $xsdt y root=$root"
    else
        [ "$root" = rsdt ] || fail "rev=$rev sin XSDT y root=$root"
        [ $((rsdt)) -ne 0 ] || fail "RSDT en 0"
    fi
    echo "ok   [$MODE] raíz $root (rsdt=$rsdt xsdt=$xsdt) con $ent entradas, checksum válido"
    [ "$lapic" = 0xfee00000 ] || fail "lapic=$lapic (se esperaba 0xfee00000)"
    [ "$lapic" = "$base" ] || fail "lapic de la MADT ($lapic) no es la base de 'apic' ($base)"
    [ "$pcat" = 1 ] && [ $((flags & 1)) -eq 1 ] || fail "MADT sin PCAT_COMPAT (flags=$flags)"
    [ "$len" -ge 44 ] || fail "MADT len=$len"
    echo "ok   [$MODE] MADT len=$len lapic=$lapic (= base de apic) flags=$flags (PCAT_COMPAT)"
    want "acpi cpus=$n enabled=$n stored=$n"
    [ "$(count '^acpi cpu acpi_id=')" -eq "$n" ] || fail "se esperaban $n líneas 'acpi cpu' ($(flat))"
    k=0
    while [ "$k" -lt "$n" ]; do
        wantre "acpi cpu acpi_id=[0-9]+ apic_id=$k flags=0x0000000[13] enabled=1 online_capable=[01]"
        k=$((k + 1))
    done
    echo "ok   [$MODE] $n CPU(s) en la MADT, apic_id 0..$((n - 1)), todas enabled"
    want "acpi ioapics=1 stored=1"
    wantre 'acpi ioapic id=[0-9]+ addr=0xfec00000 gsi_base=0'
    echo "ok   [$MODE] I/O APIC: $(printf '%s\n' "$OUT" | grep -m1 '^acpi ioapic id=')"
    wantre 'acpi isos=[1-9][0-9]* stored=[1-9][0-9]*'
    want "acpi iso bus=0 irq=0 -> gsi=2 flags=0x00000000"
    local ni
    ni=$(field 'acpi isos=' isos)
    [ "$(count '^acpi iso bus=')" -eq "$ni" ] || fail "isos=$ni y otra cantidad de líneas 'acpi iso'"
    echo "ok   [$MODE] $ni ISO, entre ellos IRQ 0 -> GSI 2: $(printf '%s\n' "$OUT" | grep '^acpi iso bus=' | sed 's/^acpi iso //' | tr '\n' ';')"
}

check_args() {
    run "acpi foo"
    want "acpi fail 1 args"
    nothave "acpi state="
    run "acpi 1 2"
    want "acpi fail 1 args"
    nothave "acpi state="
    run "acpi   "
    wantre "acpi state=ok src=$1 rsdp_from=(ebda|rom|bootinfo)"
    nothave "acpi fail"
    echo "ok   [$MODE] 'acpi foo' y 'acpi 1 2' dan 'acpi fail 1 args' sin estado; 'acpi   ' no es un argumento"
}

check_selftest() {
    local before after
    before=$(printf '%s\n' "$ACPI_OUT" | grep '^acpi ')
    run "acpitest" 60
    nothave "acpitest FAIL"
    local c
    for c in "madt_good state=ok where=-" \
             "madt_checksum state=checksum where=madt" \
             "madt_signature state=signature where=madt" \
             "madt_len30 state=length where=madt" \
             "madt_len40 state=length where=madt" \
             "madt_toolong state=length where=madt" \
             "entry_len0 state=entry where=madt_entry" \
             "entry_len1 state=entry where=madt_entry" \
             "entry_past_end state=entry where=madt_entry" \
             "entry_short_lapic state=entry where=madt_entry" \
             "entry_short_ioapic state=entry where=madt_entry" \
             "entry_short_iso state=entry where=madt_entry" \
             "entry_tail state=entry where=madt_entry" \
             "rsdp_v1_good state=ok where=-" \
             "rsdp_v2_good state=ok where=-" \
             "rsdp_signature state=signature where=rsdp" \
             "rsdp_checksum state=checksum where=rsdp" \
             "rsdp_ext_len state=length where=rsdp_ext" \
             "rsdp_ext_checksum state=checksum where=rsdp_ext" \
             "rsdt_good state=ok where=-" \
             "rsdt_nomadt state=nomadt where=rsdt" \
             "rsdt_nullptr state=nullptr where=rsdt" \
             "rsdt_len state=length where=rsdt" \
             "rsdt_checksum state=checksum where=rsdt" \
             "root_none state=noroot where=rsdt" \
             "map_range map=range" \
             "map_window map=window"; do
        want "acpitest ok $c"
    done
    want "acpitest pass=27 fail=0 reparse=ok"
    echo "ok   [$MODE] acpitest: 27 casos (checksum, firma, length, subentradas, RSDP 1.0/2.0, RSDT, mapeo), cada uno con su estado"
    run "acpi"
    after=$(printf '%s\n' "$OUT" | grep '^acpi ')
    [ "$before" = "$after" ] || fail "acpi cambió tras acpitest: antes=($(printf '%s' "$before" | tr '\n' '|')) después=($(printf '%s' "$after" | tr '\n' '|'))"
    echo "ok   [$MODE] tras acpitest el re-parseo da el mismo 'acpi' que al arrancar"
}

# suite <src> <cpus>
suite() {
    check_boot "$1" "$2"
    check_acpi "$1" "$2"
    check_args "$1"
    check_selftest
    stop_qemu
}

MODE=bios-smp1
start_bios 1
suite bios 1

MODE=bios-smp2
start_bios 2
suite bios 2

MODE=uefi-smp2
if [ -z "${OVMF_CODE:-}" ] && [ -z "${OVMF_BIOS:-}" ]; then
    if [ "${ACPI01_NO_UEFI:-0}" = 1 ]; then
        echo "SKIP [uefi] ACPI01_NO_UEFI=1 y no hay OVMF_CODE/OVMF_BIOS: el kernel NO se arrancó por UEFI"
        echo "PASS qemu_acpi01_test (solo BIOS)"
        exit 0
    fi
    fail "no hay firmware UEFI (OVMF_CODE/OVMF_BIOS); ACPI01_NO_UEFI=1 para correr solo BIOS"
fi
[ -f "$ESP/EFI/BOOT/BOOTX64.EFI" ] || fail "no hay $ESP/EFI/BOOT/BOOTX64.EFI (make uefi-image)"
[ -f "$ESP/kernel.bin" ] || fail "no hay $ESP/kernel.bin (make uefi-image)"
start_uefi 2
suite uefi 2
echo "PASS qemu_acpi01_test (BIOS -smp 1, BIOS -smp 2 y UEFI -smp 2)"
