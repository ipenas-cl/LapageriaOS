    nothave "msnx survived"
    [ "$(countre 'user killed .*')" -eq 1 ] || fail "msnx: se mató más de un proceso ($(flat))"
    local cr2
    cr2=$(field 'memsec kill' cr2)
    counters 1 0 0 2 0
    want "memsec last kind=nx pid=1 err=0x00000015 cr2=$cr2"#!/usr/bin/env bash
# MEM-SEC-01: seguridad de memoria estilo OpenBSD (docs/memsec.md):
# EFER.NXE y CR0.WP, W^X estricto en el mapeador y en las hojas, guardas sin
# mapa bajo las pilas, clasificación del #PF de anillo 3 y el comando `memsec`.
#
# Dos arranques, el mismo guion en cada uno:
#   BIOS  imagen de arranque + disco de datos IDE (-cpu qemu64), como las demás.
#   UEFI  OVMF (OVMF_CODE [+ OVMF_VARS] u OVMF_BIOS), q35, la ESP en virtio-blk
#         y un disco SATA de datos en un AHCI (para `fs`). Sin firmware la
#         prueba FALLA, salvo MEMSEC01_NO_UEFI=1, que lo dice con un SKIP.
#
# En cada arranque:
#   1. La serie del arranque dice `nx efer on`, `nx wp on` y `hh on text=`.
#   2. `memsec`: nxe=1 wp=1 wx=on cpu_nx=1; los cinco contadores en 0; kernel
#      text=rx, data/bss/pila rw+nx, todas las guardas de anillo 0 sin hoja y
#      0 hojas W+X en las tablas activas; la política de usuario y last none.
#   3. Argumentos: `memsec foo` -> `memsec fail 2 unknown`; un argumento de más
#      -> `memsec fail 1 args` (sin estado en ninguno); solo espacios no cuenta.
#   4. `memsec test-wx-map`: map_in de una hoja W+X y protect_in a W+X de una
#      hoja W+NX dan MAP_E_WX (`wx`) sin hoja nueva ni cambio; wx_map_denied 2.
#   5. `fs format` y `memsec plant` (msnx, mswx, msguard, msmap).
#   6. (a) `exec msnx`: ejecuta su pila -> #PF err 0x15 con CR2 en la pila
#      (0x412xxx), `memsec kill kind=nx`, muere solo él; nx_faults 1.
#   7. (b) `exec mswx`: escribe su .text -> #PF err 0x07 en 0x400000,
#      kind=wx; wx_faults 1.
#   8. (c) `exec msguard`: el hijo de fork y después el padre desbordan su pila
#      -> #PF err 0x06 con CR2 en la guarda 0x411xxx, kind=guard, cada uno muere
#      solo (el padre sobrevive al hijo y lee code=270 con wait); guard_faults 2.
#   9. (d) `exec msmap`: syscall 36 con W+X -> -90 (MMAP_E_WX), la guarda ->
#      -91, fuera de rango -92, prot malo -95, RW sale bien (escribe y relee),
#      la misma va otra vez -93, RX sale bien; nadie muere; wx_map_denied 3.
#  10. Estabilidad: echo, ticks avanza, `nx` (sondas de anillo 0, dos procesos
#      que ejecutan pila y datos, auditoría wx=0) y `memsec` final con los
#      contadores exactos (nx 3 = 1 + 2 de `nx`, wx 1, guard 2, map 3, other 0).
#      Ningún `kernel halted`, `#DF` ni `survived` en toda la serie.
#
# Uso: tests/qemu_memsec01_test.sh [imagen] [directorio-ESP]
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
trap 'stop_qemu; if [ -n "${MEMSEC01_SERIAL:-}" ]; then tr -d "\r" < "$SERIAL" > "$MEMSEC01_SERIAL" 2>/dev/null; fi; rm -rf "$TMP"' EXIT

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
    dd if=/dev/zero of="$TMP/data.img" bs=512 count=2048 status=none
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
    rm -rf "$TMP/esp"
    cp -R "$ESP" "$TMP/esp"
    dd if=/dev/zero of="$TMP/sata.img" bs=512 count=2048 status=none
    : > "$SERIAL"; rm -f "$MON"
    # shellcheck disable=SC2086
    qemu-system-x86_64 -machine q35 -m 256 "${fw[@]}" ${QEMU_EXTRA:-} \
        -drive "id=esp,format=raw,file=fat:rw:$TMP/esp,if=none" -device virtio-blk-pci,drive=esp,bootindex=0 \
        -device ahci,id=ahci -drive "id=sata0,file=$TMP/sata.img,format=raw,if=none" -device ide-hd,drive=sata0,bus=ahci.0 \
        -net none -display none -no-reboot -serial "file:$SERIAL" \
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
countre() { printf '%s\n' "$OUT" | grep -cxE -- "$1" || true; }
# Campo k=v de la primera línea de OUT que empieza con $1.
field() { printf '%s\n' "$OUT" | grep -m1 "^$1" | tr ' ' '\n' | sed -n "s/^$2=//p"; }

# counters <nx> <wx> <guard> <map> <other>: `memsec` y la línea exacta.
counters() {
    run "memsec"
    want "memsec nxe=1 wp=1 wx=on cpu_nx=1"
    want "memsec nx_faults=$1 wx_faults=$2 guard_faults=$3 wx_map_denied=$4 other_faults=$5"
}

check_boot() {
    local s
    s=$(tr -d '\r' < "$SERIAL")
    printf '%s\n' "$s" | grep -qx "nx efer on" || fail "el arranque no dijo 'nx efer on' (EFER.NXE)"
    printf '%s\n' "$s" | grep -qx "nx wp on" || fail "el arranque no dijo 'nx wp on' (CR0.WP)"
    printf '%s\n' "$s" | grep -qE '^hh on text=0x' || fail "el arranque no dijo 'hh on text=...'"
    if printf '%s\n' "$s" | grep -qE '^nx fail'; then fail "el arranque dijo 'nx fail ...'"; fi
    echo "ok   [$MODE] arranque: nx efer on, nx wp on, hh on (NXE, WP y W^X del kernel en nx_init)"
}

check_status() {
    run "memsec"
    want "memsec nxe=1 wp=1 wx=on cpu_nx=1"
    want "memsec nx_faults=0 wx_faults=0 guard_faults=0 wx_map_denied=0 other_faults=0"
    wantre 'memsec kernel text=rx data=rw\+nx bss=rw\+nx stack=rw\+nx kguard=[0-9]+/[0-9]+ wx_leaves=0'
    local kg a b
    kg=$(field 'memsec kernel' kguard)
    a=${kg%/*}; b=${kg#*/}
    [ -n "$a" ] && [ "$a" = "$b" ] && [ "$b" -ge 8 ] || fail "guardas de anillo 0 con hoja: kguard=$kg"
    want "memsec user text=rx data=rw+nx bss=rw+nx stack=rw+nx heap=rw+nx guard=unmapped axe1_guard=0x0040e000 axe2_guard=0x00411000 mmap=0x00600000-0x00700000"
    want "memsec last kind=none pid=0 err=0x00000000 cr2=0x0000000000000000"
    echo "ok   [$MODE] memsec: nxe=1 wp=1 wx=on, contadores en 0, kernel text rx / data, bss, pila rw+nx, kguard=$kg, 0 hojas W+X"
}

check_args() {
    run "memsec foo"
    want "memsec fail 2 unknown"
    nothave "memsec nxe="
    run "memsec test-wx-map extra"
    want "memsec fail 1 args"
    nothave "memsec test-wx-map map="
    run "memsec plant x"
    want "memsec fail 1 args"
    nothave "memsec plant ok"
    run "memsec   "
    want "memsec nxe=1 wp=1 wx=on cpu_nx=1"
    nothave "memsec fail"
    echo "ok   [$MODE] memsec foo -> fail 2 unknown; argumento de más -> fail 1 args; solo espacios no es argumento"
}

check_wxmap_kernel() {
    run "memsec test-wx-map"
    want "memsec test-wx-map map=wx protect=wx denied=2 wx_map_denied=2"
    want "memsec test-wx-map ok"
    nothave "memsec test-wx-map fail"
    counters 0 0 0 2 0
    echo "ok   [$MODE] memsec test-wx-map: map_in W+X y protect_in a W+X -> MAP_E_WX (wx), sin hoja; wx_map_denied=2"
}

check_plant() {
    run "fs format" 120
    want "fs format ok"
    run "memsec plant" 120
    want "memsec plant ok"
    echo "ok   [$MODE] fs format y memsec plant: msnx, mswx, msguard y msmap en el disco"
}

# kill_ok <pid> <err> <cr2 regex> <kind>: las dos líneas del kill, con la misma CR2.
kill_ok() {
    wantre "user killed pid=$1 vec=14 err=$2 addr=$3"
    wantre "memsec kill kind=$4 pid=$1 err=$2 cr2=$3"
    local a c
    a=$(printf '%s\n' "$OUT" | grep -m1 "^user killed pid=$1 " | sed -n 's/.* addr=//p')
    c=$(printf '%s\n' "$OUT" | grep -m1 "^memsec kill kind=$4 pid=$1 " | sed -n 's/.* cr2=//p')
    [ "$a" = "$c" ] || fail "addr=$a y cr2=$c no coinciden (pid $1)"
}

check_nx() {
    run "exec msnx" 60
    want "msnx go"
    kill_ok 1 0x00000015 '0x0000000000412[0-9a-f]{3}' nx
    nothave "msnx survived"
    [ "$(countre 'user killed .*')" -eq 1 ] || fail "msnx: se mató más de un proceso ($(flat))"
    local cr2
    cr2=$(field 'memsec kill' cr2)
    counters 1 0 0 2 0
    want "memsec last kind=nx pid=1 err=0x00000015 cr2=$cr2"
    echo "ok   [$MODE] (a) msnx ejecuta su pila: #PF err=0x15 (p user fetch) en 0x412xxx, kind=nx, muere solo él; nx_faults=1"
}

check_wx() {
    run "exec mswx" 60
    want "mswx go"
    kill_ok 1 0x00000007 '0x0000000000400000' wx
    nothave "mswx survived"
    counters 1 1 0 2 0
    echo "ok   [$MODE] (b) mswx escribe su .text: #PF err=0x07 (p write user) en 0x400000, kind=wx; wx_faults=1"
}

check_guard() {
    run "exec msguard" 60
    want "msguard go"
    want "msguard child"
    wantre 'msguard parent child=[0-9]+ code=270'
    local cp
    cp=$(printf '%s\n' "$OUT" | sed -n 's/^msguard parent child=\([0-9]*\) code=270$/\1/p')
    [ -n "$cp" ] && [ "$cp" != 1 ] || fail "msguard: pid del hijo '$cp'"
    kill_ok "$cp" 0x00000006 '0x0000000000411[0-9a-f]{3}' guard
    kill_ok 1 0x00000006 '0x0000000000411[0-9a-f]{3}' guard
    # El hijo muere antes de que el padre lea su código.
    printf '%s\n' "$OUT" | awk -v p="user killed pid=$cp " 'index($0, p) == 1 { k = NR } /^msguard parent child=/ { w = NR } END { exit !(k && w && k < w) }' \
        || fail "msguard: el kill del hijo no va antes del wait del padre ($(flat))"
    nothave "msguard survived"
    [ "$(countre 'user killed .*')" -eq 2 ] || fail "msguard: se esperaban 2 kills ($(flat))"
    counters 1 1 2 2 0
    echo "ok   [$MODE] (c) msguard: hijo de fork y padre desbordan hasta la guarda 0x411xxx (err=0x06), kind=guard, cada uno muere solo (hijo pid $cp; wait da 270); guard_faults=2"
}

check_map() {
    run "exec msmap" 60
    want "msmap wx=-90"
    want "msmap grd=-91"
    want "msmap bad=-92"
    want "msmap prt=-95"
    want "msmap w=0"
    want "msmap rw=90"
    want "msmap agn=-93"
    want "msmap x=0"
    want "msmap done"
    nothave "user killed"
    counters 1 1 2 3 0
    echo "ok   [$MODE] (d) msmap: mem_map W+X -> -90 (MMAP_E_WX, wx_map_denied=3), guarda -91, rango -92, prot -95, RW ok, repetida -93, RX ok"
}

check_stable() {
    local t1 t2
    run "echo memsec-alive"
    want "memsec-alive"
    run "ticks"
    t1=$(printf '%s\n' "$OUT" | sed -n 's/^ticks \([0-9]*\)$/\1/p')
    run "spin 10" 30
    run "ticks"
    t2=$(printf '%s\n' "$OUT" | sed -n 's/^ticks \([0-9]*\)$/\1/p')
    [ -n "$t1" ] && [ -n "$t2" ] && [ "$t2" -gt "$t1" ] || fail "el PIT no avanza tras las violaciones ($t1 -> $t2)"
    run "nx" 120
    want "nx ok efer"
    want "nx ok wp"
    wantre 'nx ok fetch err=0x00000011 .*'
    wantre 'nx ok write err=0x00000003 .*'
    wantre 'nx ok user stack err=0x00000015 .*'
    wantre 'nx ok user data err=0x00000015 .*'
    wantre 'nx ok audit wx=0 .*'
    counters 3 1 2 3 0
    run "fs ls" 60
    want "fs file msnx"
    want "fs file msmap"
    local s
    s=$(tr -d '\r' < "$SERIAL")
    if printf '%s\n' "$s" | grep -qF "kernel halted"; then fail "la serie tiene 'kernel halted'"; fi
    if printf '%s\n' "$s" | grep -qF "#DF"; then fail "la serie tiene un #DF"; fi
    if printf '%s\n' "$s" | grep -qF "survived"; then fail "un proceso sobrevivió a su violación"; fi
    echo "ok   [$MODE] tras las violaciones: echo, PIT ($t1 -> $t2), nx (audit wx=0, +2 nx de sus procesos), fs ls; sin kernel halted ni #DF; nx=3 wx=1 guard=2 map=3 other=0"
}

suite() {
    check_boot
    check_status
    check_args
    check_wxmap_kernel
    check_plant
    check_nx
    check_wx
    check_guard
    check_map
    check_stable
    stop_qemu
}

MODE=bios
start_bios
suite

MODE=uefi
if [ -z "${OVMF_CODE:-}" ] && [ -z "${OVMF_BIOS:-}" ]; then
    if [ "${MEMSEC01_NO_UEFI:-0}" = 1 ]; then
        echo "SKIP [uefi] MEMSEC01_NO_UEFI=1 y no hay OVMF_CODE/OVMF_BIOS: el kernel NO se arrancó por UEFI"
        echo "PASS qemu_memsec01_test (solo BIOS)"
        exit 0
    fi
    fail "no hay firmware UEFI (OVMF_CODE/OVMF_BIOS); MEMSEC01_NO_UEFI=1 para correr solo BIOS"
fi
[ -f "$ESP/EFI/BOOT/BOOTX64.EFI" ] || fail "no hay $ESP/EFI/BOOT/BOOTX64.EFI (make uefi-image)"
[ -f "$ESP/kernel.bin" ] || fail "no hay $ESP/kernel.bin (make uefi-image)"
start_uefi
suite
echo "PASS qemu_memsec01_test (BIOS y UEFI)"
