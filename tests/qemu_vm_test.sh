#!/usr/bin/env bash
# VM-01: fallos del kernel que detienen la máquina con diagnóstico. Cada caso
# arranca su propio QEMU, porque el kernel no vuelve.
#
# 1. `vm nullhalt`: desreferencia de NULL en anillo 0, sin sonda. Antes la
#    página 0 estaba en la identidad baja (se leía el IVT) y demand_map mapeaba
#    cualquier va de 0 a 128 MiB tras un #PF no presente de anillo 0: el comando
#    seguía (`vm null survived`). Ahora cpu_fault imprime la línea del #PF
#    (código decodificado, CR2 y RIP en 64 bits), `kernel #PF not
#    demand-mapped: badva` y `kernel halted`, y no vuelve el prompt.
# 2. `vm kovf`: recursión sin fin en anillo 0 sobre la pila del shell. Cae en la
#    guarda 0xFFFFFFFF80086000; el #PF no se puede apilar y es #DF, que corre en
#    TSS.ist1, imprime `exception: vector 8 #DF double fault` y detiene el kernel.
#    Antes el desborde seguía en silencio sobre la pila de TSS.rsp0 (0x85xxx).
#
# QEMU corre con -no-reboot: un triple fault lo cerraría y la prueba falla.
# Uso: tests/qemu_vm_test.sh [imagen]
# Necesita: qemu-system-x86_64, socat.
set -u
IMAGE=${1:-build/lapageriaos.img}
DATA_SRC=$(dirname "$IMAGE")/data.img
if [ ! -f "$DATA_SRC" ]; then echo "FAIL: no data image $DATA_SRC"; exit 1; fi
TMP=$(mktemp -d); MON=$TMP/mon.sock; SERIAL=$TMP/serial.log
DATA=$TMP/data.img
BOOT=$TMP/boot.img
QPID=""

stop_qemu() {
    if [ -n "${QPID:-}" ] && kill -0 "$QPID" 2>/dev/null; then
        echo quit | socat - UNIX-CONNECT:"$MON" >/dev/null 2>&1 || true
        local i
        for i in $(seq 50); do
            if ! kill -0 "$QPID" 2>/dev/null; then
                wait "$QPID" 2>/dev/null || true
                QPID=""
                return 0
            fi
            sleep 0.1
        done
        kill "$QPID" 2>/dev/null || true
        wait "$QPID" 2>/dev/null || true
        QPID=""
    fi
}
trap 'stop_qemu; rm -rf "$TMP"' EXIT

fail() {
    echo "FAIL: $*"
    echo "--- serial ---"
    tr -d '\r' < "$SERIAL" 2>/dev/null | tail -40 || true
    exit 1
}

mon() { echo "$1" | socat - UNIX-CONNECT:"$MON" >/dev/null; }
typeline() {
    local s=$1 i c k
    for ((i = 0; i < ${#s}; i++)); do
        c=${s:i:1}
        case "$c" in " ") k=spc ;; *) k=$c ;; esac
        mon "sendkey $k"
    done
    mon "sendkey ret"
    sleep 0.3
}

# Arranca con copias nuevas de la imagen y del disco, y espera el prompt.
boot() {
    stop_qemu
    cp "$IMAGE" "$BOOT"
    cp "$DATA_SRC" "$DATA"
    : > "$SERIAL"
    rm -f "$MON"
    qemu-system-x86_64 -cpu qemu64 -drive format=raw,file="$BOOT" \
        -drive file="$DATA",format=raw,if=ide,index=1 \
        -display none -no-reboot \
        -serial file:"$SERIAL" -monitor unix:"$MON",server,nowait &
    QPID=$!
    sleep 0.5
    kill -0 "$QPID" 2>/dev/null || fail "qemu did not start"
    for _ in $(seq 150); do grep -q "lapageria> " "$SERIAL" 2>/dev/null && break; sleep 0.2; done
    grep -q "lapageria> " "$SERIAL" || fail "no shell prompt"
}

# Escribe el comando y espera `kernel halted` (o 5 s). Deja la serie en $clean
# y falla si QEMU se cerró o si volvió el prompt.
halt_case() {
    local before after
    before=$(grep -c "lapageria> " "$SERIAL")
    typeline "$1"
    for _ in $(seq 50); do grep -q "kernel halted" "$SERIAL" 2>/dev/null && break; sleep 0.1; done
    sleep 1
    clean=$(tr -d '\r' < "$SERIAL")
    kill -0 "$QPID" 2>/dev/null || fail "$1: qemu exited (triple fault?)"
    after=$(grep -c "lapageria> " "$SERIAL")
    [ "$after" = "$before" ] || fail "$1: the shell came back"
}

boot
halt_case "vm nullhalt"
printf '%s\n' "$clean" | grep -qx "vm reading NULL" || fail "vm nullhalt did not run"
printf '%s\n' "$clean" | grep -q "vm null survived" && fail "NULL read in ring 0 returned a value: page 0 was mapped"
printf '%s\n' "$clean" | grep -Eqx "exception: vector 14 #PF page fault err=0x00000000 \(np read kernel\) cr2=0x0000000000000000 rip=0xffffffff80[0-9a-f]{6}" \
    || fail "no #PF line with cr2=0 and a kernel rip"
printf '%s\n' "$clean" | grep -qx "kernel #PF not demand-mapped: badva" || fail "no 'kernel #PF not demand-mapped: badva'"
printf '%s\n' "$clean" | grep -qx "kernel halted" || fail "no 'kernel halted'"
echo "ok   NULL en anillo 0 sin sonda: #PF (np read kernel) cr2=0, demand_map la niega (badva), kernel halted, sin prompt ni triple fault"

boot
halt_case "vm kovf"
printf '%s\n' "$clean" | grep -qx "vm overflowing the kernel stack" || fail "vm kovf did not run"
printf '%s\n' "$clean" | grep -q "vm kovf survived" && fail "kernel stack overflow returned"
printf '%s\n' "$clean" | grep -Eqx "exception: vector 8 #DF double fault err=0x00000000 rip=0xffffffff80[0-9a-f]{6}" \
    || fail "kernel stack overflow did not end in #DF with a kernel rip"
printf '%s\n' "$clean" | grep -qx "kernel halted" || fail "no 'kernel halted' after #DF"
echo "ok   desborde de la pila del kernel: cae en la guarda 0xffffffff80086000, #DF en la pila IST1, kernel halted, sin triple fault"
