#!/usr/bin/env bash
# COW-01: copia en escritura en fork.
#
# `fork plant` escribe cow y cowq (AXE2 de src/user/) en el disco. Todo corre
# en anillo 3; las métricas salen del kernel: la syscall 35 mem_stat (solo la
# zona global) y `fork cow` / `fork free` en el shell.
#
#   exec cow     (a) tras fork el marco de val tiene 2 referencias y fork solo
#                gastó las tablas del hijo (4 marcos: PML4, PDPT, PD y la tabla
#                de 0x400000) más las copias COW que ya hubo; una escritura del
#                kernel (trace_ctl op 5 en kbuf) y una de anillo 3 (val = 22)
#                copian una página cada una.
#                (b) la escritura del hijo no llega al padre (val sigue en 33,
#                kbuf en 0) y la del padre no llega al hijo (el hijo ve 44, no
#                55); con 1 referencia la escritura no copia (reuse).
#                (e) tres hijos escriben la misma página compartida, el primero
#                con un nieto: códigos 101, 102, 103 y 200, el padre en 55.
#                (d) con todos recogidos, leak=0 y shared=0 dentro del
#                programa, y `fork free` / `fork cow` iguales que antes.
#   zone exec    (c) cowq en una zona de 20 páginas: el hijo llena la cuota
#                (syscall 8 hasta -42) y escribe la página compartida: `cow
#                deny ... why=quota`, muere con 270 (256 + #PF) y el padre
#                sigue con val = 33; su escritura no copia (1 referencia). La
#                zona queda en pag=0 y el pool igual.
#
# Uso: tests/qemu_cow_test.sh [imagen]
# Necesita: qemu-system-x86_64, socat.
set -u
IMAGE=${1:-build/lapageriaos.img}
DATA_SRC=$(dirname "$IMAGE")/data.img
if [ ! -f "$DATA_SRC" ]; then echo "FAIL: no data image $DATA_SRC"; exit 1; fi
TMP=$(mktemp -d); MON=$TMP/mon.sock; SERIAL=$TMP/serial.log
DATA=$TMP/data.img
BOOT=$TMP/boot.img
cp "$IMAGE" "$BOOT"
QPID=""
SECTORS=$(( $(wc -c < "$DATA_SRC") / 512 ))
dd if=/dev/zero of="$DATA" bs=512 count="$SECTORS" status=none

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
    tr -d '\r' < "$SERIAL" 2>/dev/null | tail -60 || true
    exit 1
}

: > "$SERIAL"
rm -f "$MON"
# shellcheck disable=SC2086
qemu-system-x86_64 -cpu qemu64 ${QEMU_EXTRA:-} -drive format=raw,file="$BOOT" \
    -drive file="$DATA",format=raw,if=ide,index=1 \
    -display none -no-reboot \
    -serial file:"$SERIAL" -monitor unix:"$MON",server,nowait &
QPID=$!
sleep 0.5
kill -0 "$QPID" 2>/dev/null || fail "qemu did not start"

mon() { echo "$1" | socat - UNIX-CONNECT:"$MON" >/dev/null; }
typeline() {
    local s=$1 i c k
    for ((i = 0; i < ${#s}; i++)); do
        c=${s:i:1}
        case "$c" in " ") k=spc ;; "-") k=minus ;; "/") k=slash ;; *) k=$c ;; esac
        mon "sendkey $k"
    done
    mon "sendkey ret"
    sleep 0.3
}
prompts() { grep -c "lapageria> " "$SERIAL" 2>/dev/null || true; }
typewait() {
    local before n i
    before=$(prompts)
    typeline "$1"
    for i in $(seq "${2:-300}"); do
        n=$(prompts)
        if [ "${n:-0}" -gt "${before:-0}" ]; then return 0; fi
        sleep 0.1
    done
    fail "no prompt after: $1"
}
has() { tr -d '\r' < "$SERIAL" | grep -qx "$1"; }
# Lo que salió desde el último comando `$1`.
since() { tr -d '\r' < "$SERIAL" | awk -v c="lapageria> $1" '$0 == c { buf = "" ; next } { buf = buf $0 "\n" } END { printf "%s", buf }'; }
# La línea exacta tiene que estar en $out.
need() { printf '%s\n' "$out" | grep -qx -- "$1" || fail "$2: falta [$1]: $out"; }
# Un campo k=v de la primera línea de $out que empieza con $1.
field() { printf '%s\n' "$out" | awk -v p="$1" -v k="$2" 'index($0, p) == 1 { for (i = 1; i <= NF; i++) { split($i, a, "="); if (a[1] == k) { print a[2]; exit } } }'; }
pmm_free() {
    typewait "fork free" 50
    since "fork free" | sed -n 's/^fork pmm free=\([0-9][0-9]*\)$/\1/p' | tail -1
}
cow_line() {
    typewait "fork cow" 50
    since "fork cow" | grep -E '^fork cow free=' | tail -1
}
cow_field() { printf '%s\n' "$1" | tr ' ' '\n' | sed -n "s/^$2=\([0-9-][0-9]*\)$/\1/p"; }

for _ in $(seq 150); do grep -q "lapageria> " "$SERIAL" 2>/dev/null && break; sleep 0.2; done
grep -q "lapageria> " "$SERIAL" || fail "no shell prompt"

typewait "fs format" 100
typewait "exec plant" 200
has "exec plant ok" || fail "exec plant: $(since 'exec plant')"
typewait "fork plant" 400
has "fork plant ok" || fail "fork plant: $(since 'fork plant')"
typewait "fs ls" 100
out=$(since "fs ls")
need "fs file cow" "fork plant no escribió cow en la raíz"
need "fs file cowq" "fork plant no escribió cowq en la raíz"
echo "ok   fork plant: cow y cowq en el disco"

# El primer exec de la sesión toma las tablas compartidas del kernel
# (shared_init); el pool de referencia se mide después.
typewait "exec hola" 300
free0=$(pmm_free)
[ -n "$free0" ] || fail "fork free no dio el pool"
cow0=$(cow_line)
[ -n "$cow0" ] || fail "fork cow no dio las métricas: $(since 'fork cow')"
[ "$(cow_field "$cow0" free)" = "$free0" ] || fail "fork cow free distinto de fork free: $cow0 / $free0"
[ "$(cow_field "$cow0" shared)" = 0 ] || fail "hay marcos compartidos sin procesos: $cow0"
copies0=$(cow_field "$cow0" copies)
denied0=$(cow_field "$cow0" denied)

# ---- exec cow: a, b, e y d ----
typewait "exec cow" 900
out=$(since "exec cow")
printf '%s\n' "$out" | grep -q "user killed" && fail "exec cow: lo mataron: $out"
printf '%s\n' "$out" | grep -q "cow deny" && fail "exec cow: COW negado en la zona global: $out"
need "cow start refs=1 bad=-81 nomap=-82" "antes de fork: val con 1 referencia, selector malo -81 y va sin mapa -82 (códigos distintos)"

# (a) compartir sin duplicar marcos hasta escribir.
need "cow done" "cow no terminó"
line=$(printf '%s\n' "$out" | grep '^cow a child refs=' | head -1)
[ -n "$line" ] || fail "(a) el hijo no midió: $out"
refs_a=$(printf '%s\n' "$line" | sed -n 's/^cow a child refs=\([0-9-]*\) .*/\1/p')
tables_a=$(printf '%s\n' "$line" | sed -n 's/.* tables=\([0-9-]*\) .*/\1/p')
shared_a=$(printf '%s\n' "$line" | sed -n 's/.* shared=\([0-9-]*\) .*/\1/p')
[ "$refs_a" = 2 ] || fail "(a) tras fork el marco de val no tiene 2 referencias (refs=$refs_a): $line"
[ "$tables_a" = 4 ] || fail "(a) fork gastó $tables_a marcos además de las copias COW; con COW son solo las 4 tablas del hijo: $line"
[ "${shared_a:-0}" -ge 3 ] || fail "(a) menos de 3 marcos compartidos tras fork (texto, datos, bss): $line"
need "cow a child refs=2 tables=4 shared=$shared_a val=33" "(a) el hijo ve val=33 compartido"
need "cow a child kwrite=9 refs=1 copied=1" "(a) la escritura del kernel en kbuf (trace_ctl 5) no copió una página"
need "cow a child wrote val=22 refs=1 copied=1" "(a) la escritura de anillo 3 en val no copió una página"
echo "ok   (a) tras fork val tiene 2 referencias, fork gastó solo las 4 tablas del hijo, $shared_a marcos compartidos; escribir copia una página (anillo 0: trace_ctl en kbuf; anillo 3: val)"

# (b) aislamiento en las dos direcciones.
need "cow a parent wait=7 val=33 kbuf=0" "(b) la escritura del hijo llegó al padre"
need "cow a parent refs=1 reuse=1 copies=0 val=44" "(b) con 1 referencia la escritura del padre copió o no pasó por COW"
need "cow b parent val=55 copied=1" "(b) la escritura del padre no copió la página compartida"
need "cow b child val=44 refs=1" "(b) la escritura del padre llegó al hijo"
need "cow b parent wait=44 val=55" "(b) el padre no recogió 44"
printf '%s\n' "$out" | grep -q "cow b child timeout" && fail "(b) el hijo no vio bajar las referencias: $out"
echo "ok   (b) el hijo escribe y el padre sigue en 33 (kbuf en 0); el padre escribe 55 y el hijo sigue en 44; con 1 referencia no hay copia"

# (e) varios hijos y un nieto.
for k in 1 2 3; do
    printf '%s\n' "$out" | grep -Eqx "cow e child k=$k before=[2-9] val=10$k" || fail "(e) el hijo $k no vio la página compartida o no escribió: $out"
done
printf '%s\n' "$out" | grep -Eqx "cow e grand before=[2-9] val=200" || fail "(e) el nieto no compartió la página o no escribió: $out"
need "cow e child k=1 grand=200 mine=101" "(e) el hijo 1 no recogió al nieto o su val cambió"
need "cow e parent codes=101,102,103 val=55" "(e) el padre no recogió 101, 102 y 103 o su val cambió"
echo "ok   (e) tres hijos escriben la misma página compartida (101, 102, 103) y un nieto (200): cada uno ve lo suyo, el padre sigue en 55"

# (d) sin fugas.
need "cow d leak=0 shared=0" "(d) el programa ve marcos de menos o compartidos al final"
printf '%s\n' "$out" | grep -Eqx "exit pid=1 freed=[0-9]+" || fail "el padre no salió: $out"
need "exec ok" "exec cow no terminó"
free1=$(pmm_free)
[ "$free1" = "$free0" ] || fail "(d) el pool quedó en $free1, antes $free0 (fuga de marcos)"
cow1=$(cow_line)
[ "$(cow_field "$cow1" shared)" = 0 ] || fail "(d) quedaron marcos compartidos: $cow1"
[ "$(cow_field "$cow1" free)" = "$free0" ] || fail "(d) fork cow free=$(cow_field "$cow1" free), antes $free0"
copies1=$(cow_field "$cow1" copies)
[ $((copies1 - copies0)) -ge 6 ] || fail "(d) menos copias COW de las esperadas: $cow0 -> $cow1"
[ "$(cow_field "$cow1" denied)" = "$denied0" ] || fail "(d) hubo COW negados en la zona global: $cow1"
echo "ok   (d) con padre, hijos y nieto fuera: pool igual ($free0), 0 marcos compartidos, $((copies1 - copies0)) copias COW"

# ---- (c) cuota de la zona al copiar ----
typewait "zone create zc 20" 200
typewait "zone fork zc" 100
has "zone fork ok" || fail "zone fork zc: $(since 'zone fork zc')"
typewait "zone exec zc cowq" 900
out=$(since "zone exec zc cowq")
need "cowq start stat=-80" "(c) mem_stat desde una zona no dio MSTAT_E_DENIED (-80)"
need "cowq child alloc=$(field 'cowq child alloc=' alloc) err=-42" "(c) el hijo no llegó a la cuota con la syscall 8 (ZONE_E_QUOTA)"
deny=$(printf '%s\n' "$out" | grep -E '^cow deny pid=[0-9]+ va=0x0000000000401000 why=quota$' | head -1)
[ -n "$deny" ] || fail "(c) la escritura COW con la cuota llena no se negó por cuota: $out"
cpid=$(printf '%s\n' "$deny" | sed 's/^cow deny pid=\([0-9]*\) .*/\1/')
printf '%s\n' "$out" | grep -Eqx "user killed pid=$cpid vec=14 err=0x00000007 addr=0x0000000000401[0-9a-f]{3}" || fail "(c) el hijo $cpid no murió por el #PF de la escritura: $out"
printf '%s\n' "$out" | grep -q "cowq child survived" && fail "(c) el hijo sobrevivió a la escritura sin cuota: $out"
need "cowq parent wait=270 pid=0" "(c) el padre no recogió al hijo con 270 (256 + #PF)"
need "cowq parent val=33" "(c) el marco compartido cambió"
need "cowq parent wrote=66" "(c) el padre no pudo escribir su página (1 referencia, sin cuota)"
need "zone exec ok" "(c) zone exec zc cowq dejó marcos tomados o la zona con páginas"
typewait "zone ls" 100
tr -d '\r' < "$SERIAL" | grep -E '^zone [0-9]+ zc root=' | tail -1 | grep -q "pag=0 " || fail "(c) la zona zc quedó con páginas: $(since 'zone ls')"
free2=$(pmm_free)
[ "$free2" = "$free0" ] || fail "(c) el pool quedó en $free2, antes $free0"
cow2=$(cow_line)
[ "$(cow_field "$cow2" shared)" = 0 ] || fail "(c) quedaron marcos compartidos: $cow2"
[ "$(cow_field "$cow2" denied)" = $((denied0 + 1)) ] || fail "(c) denied no subió en 1: $cow0 -> $cow2"
echo "ok   (c) cuota llena al copiar: cow deny why=quota, el hijo $cpid muere con 270, el padre sigue en 33 y escribe sin copiar; zona en pag=0, pool igual ($free0)"

typewait "echo vivo cow" 50
has "vivo cow" || fail "el shell no respondió"
echo "ok   cow: el shell sigue"
