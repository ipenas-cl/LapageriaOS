#!/usr/bin/env bash
# DTRACE-01: el trazador con filtros en el kernel, en su propio QEMU
# (docs/trace.md). Todo se maneja con el comando `trace` del shell (que no es un
# proceso); los programas de prueba son dtz (src/user/dtz.lap, `trace plant`) y
# gasta (`fork plant`).
#
#   (a) estado inicial: `trace stat` y `trace filter` en una línea, sin filtro
#       (zone=- pid=- ev=-, que no es zona 0 ni pid 0); 21 sondas con zone-state.
#   (b) trace off, cinco sondas elegidas, trace on, `zone create` + `zone boot
#       dz bg` de un manifiesto con dtz, trace off, trace dump: cada syscall de
#       dtz con su pid y su zona reales; getpid devuelve el pid, las 23 y 24
#       devuelven -70 (TRACE_E_DENIED) con su zone-deny (b 5), exit lleva 42;
#       los caracteres de la syscall 1 forman lo que dtz imprimió; switch
#       shell -> dtz y dtz -> shell con pid y zona de los dos lados; zone-state
#       create (0 -> 1), boot (1 -> 2) y exited (2 -> 3) en orden. dtz, desde
#       la zona, intentó apagar el maestro, prender todo, quitar el filtro,
#       vaciar el anillo y leerlo: todo -70, su búfer quedó intacto y el estado
#       del trazador es el de antes.
#   (c) dos gasta en dos zonas en segundo plano: switch entre procesos con los
#       pares (pid, zona) correctos de los dos lados; zone-state cpu-stopped
#       (2 -> 5) de la que tiene cputot, halt (2 -> 4) y destroy (4 -> 0).
#   (d) filtros antes de grabar: por zona (solo eventos de esa zona; los de la
#       global cuentan como filtered, no ocupan lugar), por tipo de evento y por
#       pid (pid 1, y pid 0 = el shell, que es un valor y no "sin filtro").
#   (e) desborde: `traza ls` con sys-enter y sys-exit graba más de 1024: dropped
#       = rec - 1024, used=1024/1024, y las 1024 que quedan están completas,
#       con nombres válidos, tick y marca de ciclos que no bajan.
#   (f) bordes: sonda, zona y comando inexistentes, pid negativo, listas mal
#       formadas, dump 0, negativo, enorme y no numérico: cada uno con su
#       código (-22 argumento, -71 zona inexistente, -72 sonda inexistente) y
#       sin cambiar el filtro; `exec dtz` (zona global) prueba los mismos
#       bordes en las syscalls 23 y 24, con punteros malos (-14) y max fuera
#       de rango; `traza ptr` y `traza zone 1` (-70, distinto del -1 de la
#       máscara) siguen.
#
# Cada comprobación que falla deja una línea FAIL y la prueba sigue; termina en
# 1 si hubo alguna. Si el shell deja de contestar, termina ahí.
# Uso: tests/qemu_dtrace_test.sh [imagen]. Necesita qemu-system-x86_64 y socat.
# DTRACE_SERIAL=ruta guarda el serial.
set -u
IMAGE=${1:-build/lapageriaos.img}
DATA_SRC=$(dirname "$IMAGE")/data.img
if [ ! -f "$DATA_SRC" ]; then echo "FAIL: no data image $DATA_SRC"; exit 1; fi
command -v socat >/dev/null || { echo "FAIL: falta socat"; exit 1; }
TMP=$(mktemp -d); MON=$TMP/mon.sock; SERIAL=$TMP/serial.log
DATA=$TMP/data.img
BOOT=$TMP/boot.img
cp "$IMAGE" "$BOOT"
QPID=""
NFAIL=0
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
trap 'stop_qemu; if [ -n "${DTRACE_SERIAL:-}" ]; then tr -d "\r" < "$SERIAL" > "$DTRACE_SERIAL"; fi; rm -rf "$TMP"' EXIT

fail() {
    echo "FAIL: $*"
    echo "--- serial ---"
    tr -d '\r' < "$SERIAL" 2>/dev/null | tail -60 || true
    exit 1
}
bad() {
    echo "FAIL: $*"
    NFAIL=$((NFAIL + 1))
}
MARK=0
okif() {
    if [ "$NFAIL" -eq "$MARK" ]; then echo "ok   $*"; else echo "FAIL: sección con $((NFAIL - MARK)) fallas: $*"; fi
    MARK=$NFAIL
}

start_qemu() {
    : > "$SERIAL"
    rm -f "$MON"
    # shellcheck disable=SC2086
    qemu-system-x86_64 -cpu qemu64 ${QEMU_EXTRA:-} -drive format=raw,file="$BOOT" \
        -drive file="$DATA",format=raw,if=ide,index=1 \
        -display none -no-reboot -nic none \
        -serial file:"$SERIAL" -monitor unix:"$MON",server,nowait &
    QPID=$!
    sleep 0.5
    kill -0 "$QPID" 2>/dev/null || fail "qemu did not start"
}

mon() { echo "$1" | socat - UNIX-CONNECT:"$MON" >/dev/null; }
typeline() {
    local s=$1 i c k
    for ((i = 0; i < ${#s}; i++)); do
        c=${s:i:1}
        case "$c" in " ") k=spc ;; "-") k=minus ;; "/") k=slash ;; ".") k=dot ;; "=") k=equal ;; ",") k=comma ;; *) k=$c ;; esac
        mon "sendkey $k"
    done
    mon "sendkey ret"
    sleep 0.2
}
prompts() { grep -c "lapageria> " "$SERIAL" 2>/dev/null || true; }
typewait() {
    local before n i
    before=$(prompts)
    typeline "$1"
    for i in $(seq "$2"); do
        n=$(prompts)
        if [ "${n:-0}" -gt "${before:-0}" ]; then return 0; fi
        sleep 0.1
    done
    fail "no prompt after: $1"
}
clean() { tr -d '\r' < "$SERIAL"; }
count() { clean | grep -cx "$1" || true; }
waitcount() {
    local i
    for i in $(seq "$3"); do
        if [ "$(count "$1")" -ge "$2" ]; then return 0; fi
        sleep 0.1
    done
    return 1
}
# Como count y waitcount, para líneas que empiezan con $1 y siguen con un
# espacio o terminan (`zone bg end <z> estado=<e> pag=<n>`).
countpre() { clean | grep -c -- "^$1\( \|\$\)" || true; }
waitpre() {
    local i
    for i in $(seq "$3"); do
        if [ "$(countpre "$1")" -ge "$2" ]; then return 0; fi
        sleep 0.1
    done
    return 1
}
# Cuando terminan las zonas en segundo plano, la primera tecla que llega hace
# que el shell imprima `zone bg fin ...` y vuelva a mostrar el prompt, y ese
# prompt de más adelanta a typewait. sync_shell teclea `echo syncN` y espera
# la línea `syncN` (no un prompt) y un momento más.
NSYNC=0
sync_shell() {
    local i
    NSYNC=$((NSYNC + 1))
    typeline "echo sync$NSYNC"
    for i in $(seq 100); do
        clean | grep -qx "sync$NSYNC" && break
        sleep 0.1
    done
    sleep 0.5
}
# Salida de la última corrida del comando $1 (hasta el prompt siguiente).
win() {
    clean | awk -v c="lapageria> $1" '
        $0 == c { buf = ""; cap = 1; next }
        cap && /^lapageria> / { cap = 0 }
        cap { buf = buf $0 "\n" }
        END { printf "%s", buf }'
}
# want <comando> <línea exacta> [décimas]
want() {
    local i
    typewait "$1" "${3:-50}"
    for i in $(seq 20); do
        win "$1" | grep -qx -- "$2" && return 0
        sleep 0.1
    done
    bad "'$1' debía dar '$2': $(win "$1" | tr '\n' '|')"
}
mf() {
    local f=$1 l
    shift
    typewait "fs rm $f" 30
    for l in "$@"; do
        typewait "fs append $f $l" 30
    done
}
# Líneas `t ...` de la última corrida de $1.
evs() { win "$1" | grep '^t '; }
# Campo k=v de la última línea `trace stat ...` de la última corrida de $1.
statf() { win "$1" | grep '^trace stat ' | tail -1 | tr ' ' '\n' | sed -n "s/^$2=//p"; }

# Sondas válidas (nombres de trace ls).
NAMES="sys-enter sys-exit switch pf pit pg-alloc pg-free blk-read blk-write net-rx net-tx irq-kbd irq-net udp-rx udp-tx tcp-state tcp-retx tcp-rst zone-switch zone-deny zone-state"

# Forma de cada línea, nombres válidos, tick y marca de ciclos que no bajan.
# Imprime cuántas líneas; sale con 1 (y el motivo en stderr) si algo falla.
shape() {
    awk -v names="$NAMES" '
    BEGIN { split(names, nn, " "); for (i in nn) ok[nn[i]] = 1 }
    function no(m) { print m > "/dev/stderr"; bad = 1 }
    {
        n++
        if ($0 !~ /^t [0-9]+ [a-z-]+ pid -?[0-9]+ a -?[0-9]+ b -?[0-9]+ z [0-9]+ c [0-9]+$/) no("línea mal formada: " $0)
        if (!($3 in ok)) no("sonda desconocida: " $0)
        if (n > 1 && $2 + 0 < pt) no("el tick baja en: " $0)
        if (n > 1 && $13 + 0 < pc) no("la marca de ciclos baja en: " $0)
        pt = $2 + 0; pc = $13 + 0
    }
    END { print n + 0; exit bad }'
}

start_qemu
for _ in $(seq 150); do grep -q "lapageria> " "$SERIAL" 2>/dev/null && break; sleep 0.2; done
grep -q "lapageria> " "$SERIAL" || fail "no shell prompt"

typewait "fs format" 50
want "fork plant" "fork plant ok" 400
for f in fork fwait fexec fhijo ptab wblk; do typewait "fs rm $f" 30; done
want "trace plant" "trace plant ok" 100
typewait "fs mkdir /m" 30
mf /m/dz "name=dz" "program=dtz" "mem=32" "syscalls=1,3,5"
mf /m/dg "name=dg" "program=gasta" "mem=16"
mf /m/dc "name=dc" "program=gasta" "mem=16" "cputot=20"

# (a) Estado inicial.
want "trace stat" "trace stat on rec=0 dropped=0 nested=0 filtered=0 used=0/1024 zone=- pid=- ev=-"
want "trace filter" "trace filter zone=- pid=- ev=-"
typewait "trace ls" 50
win "trace ls" | grep -qx "20 zone-state off 0" || bad "trace ls sin '20 zone-state off 0': $(win 'trace ls' | tail -3 | tr '\n' '|')"
[ "$(win 'trace ls' | grep -c '^[0-9]* [a-z-]* off 0$')" = 21 ] || bad "trace ls: no son 21 sondas apagadas"
okif "(a) inicial: trace stat on rec=0 ... used=0/1024 sin filtro (zone=- pid=- ev=-), 21 sondas apagadas con zone-state"

# (b) Un programa en una zona.
want "trace off" "trace off"
for p in sys-enter sys-exit switch zone-state zone-deny; do want "trace on $p" "trace on $p"; done
want "trace clear" "trace clear"
want "trace stat" "trace stat off rec=0 dropped=0 nested=0 filtered=0 used=0/1024 zone=- pid=- ev=-"
want "trace on" "trace on"
typewait "zone create /m/dz" 50
Z=$(win "zone create /m/dz" | sed -n 's/^zone created \([0-9]*\) dz defined$/\1/p')
[ -n "$Z" ] || bad "zone create /m/dz: $(win 'zone create /m/dz' | tr '\n' '|')"
Z=${Z:-1}
nend=$(countpre "zone bg end dz estado=exited")
typewait "zone boot dz bg" 50
waitpre "zone bg end dz estado=exited" $((nend + 1)) 100 || bad "dz no terminó: $(clean | tail -5 | tr '\n' '|')"
sync_shell
P=$(clean | sed -n 's/^zone boot bg dz pid=\([0-9]*\)$/\1/p' | tail -1)
[ -n "$P" ] || bad "falta 'zone boot bg dz pid=...'"
P=${P:-1}
clean | grep -qx "dtz z $P 11111111" || bad "dtz en la zona: falta 'dtz z $P 11111111': $(clean | grep '^dtz' | tr '\n' '|')"
clean | grep -qx "dtz z ok" || bad "dtz en la zona no dio 'dtz z ok'"
typewait "trace stat" 30
[ "$(win 'trace stat' | grep -c '^trace stat on rec=[1-9][0-9]* dropped=0 nested=0 filtered=0 used=[1-9][0-9]*/1024 zone=- pid=- ev=-$')" = 1 ] \
    || bad "trace stat tras dtz (dtz quiso apagar, vaciar y quitar filtros): $(win 'trace stat')"
typewait "trace ls" 50
on=$(win "trace ls" | awk '$3 == "on" { printf "%s ", $2 }')
[ "$on" = "sys-enter sys-exit switch zone-deny zone-state " ] || bad "sondas elegidas tras dtz: [$on]"
want "trace off" "trace off"
typewait "trace dump" 200
d=$(evs "trace dump")
rec=$(statf "trace stat" rec)
nd=$(printf '%s\n' "$d" | shape 2> "$TMP/shape.err") || bad "dump: $(head -3 "$TMP/shape.err")"
[ "$nd" = "$rec" ] || bad "dump trajo $nd líneas, trace stat dice rec=$rec"
win "trace dump" | grep -qx "trace end n $nd lost 0" || bad "dump: falta 'trace end n $nd lost 0'"
printf '%s\n' "$d" | awk -v P="$P" -v Z="$Z" '
function no(m) { print m > "/dev/stderr"; bad = 1 }
{
    ev = $3; pid = $5; a = $7; b = $9; z = $11
    if (pid == P && z != Z) no("pid " P " fuera de la zona " Z ": " $0)
    if (ev == "sys-enter" && pid == P) {
        ne++
        if (a == 1) s = s sprintf("%c", b)
        if (a == 5) { nexit++; if (b != 42) no("exit sin 42: " $0) }
    }
    if (ev == "sys-exit" && pid == P) {
        nx++
        if (a == 3 && b != P) no("getpid no devolvió " P ": " $0)
        if (a == 23) { if (b != -70) no("23 no dio -70: " $0); n23++ }
        if (a == 24) { if (b != -70) no("24 no dio -70: " $0); n24++ }
        if (a == 1 && b != 0) no("syscall 1 no dio 0: " $0)
        if (a == 5) no("sys-exit de exit: " $0)
    }
    if (ev == "sys-enter" || ev == "sys-exit") if (pid != P) no("syscall de otro pid: " $0)
    if (ev == "zone-deny") {
        if (pid != P || b != 5 || z != Z) no("zone-deny que no es de dtz con b 5: " $0)
        if (a == 23) d23++
        if (a == 24) d24++
    }
    if (ev == "switch") {
        if (pid == 0 && z == 0 && a == P && b == Z) { nin++ }
        else if (pid == P && z == Z && a == 0 && b == 0) { nout++ }
        else { no("switch con pares (pid, zona) que no son shell/dtz: " $0) }
    }
    if (ev == "zone-state") {
        if (z != Z) no("zone-state de otra zona: " $0)
        st = st a ">" b "/" pid " "
    }
}
END {
    want = sprintf("dtz z %d 11111111\ndtz z ok\n", P)
    if (index(s, want) == 0) no("los caracteres de la syscall 1 no forman lo que imprimió dtz: [" s "]")
    if (nexit != 1) no("exit: " nexit " sys-enter de la 5")
    if (ne != nx + 1) no("sys-enter " ne " y sys-exit " nx ": esperaba una entrada más (exit)")
    if (n23 != 6 || n24 != 2) no("sys-exit de 23 y 24: " n23 " y " n24 ", esperaba 6 y 2")
    if (d23 != 6 || d24 != 2) no("zone-deny de 23 y 24: " d23 " y " d24 ", esperaba 6 y 2")
    if (nin < 1 || nout < 1) no("switch shell -> dtz: " nin ", dtz -> shell: " nout)
    if (st != "0>1/0 1>2/0 2>3/" P " ") no("zone-state: [" st "], esperaba create, boot y exited")
    printf "%d syscalls (%d sys-exit), 23 x%d y 24 x%d con -70, switch in %d out %d\n", ne, nx, n23, n24, nin, nout
    exit bad
}' > "$TMP/b.out" 2> "$TMP/b.err" || bad "(b) anillo: $(head -5 "$TMP/b.err" | tr '\n' '|')"
okif "(b) dtz en la zona $Z (pid $P): $(cat "$TMP/b.out"); exit 42; caracteres = lo impreso; zone-state 0>1 1>2 2>3; dtz no cambió el trazador"

# (c) Dos procesos en dos zonas: switch entre procesos, cpu-stopped, halt, destroy.
want "trace clear" "trace clear"
want "trace on" "trace on"
typewait "zone create /m/dg" 50
ZG=$(win "zone create /m/dg" | sed -n 's/^zone created \([0-9]*\) dg defined$/\1/p')
typewait "zone create /m/dc" 50
ZC=$(win "zone create /m/dc" | sed -n 's/^zone created \([0-9]*\) dc defined$/\1/p')
[ -n "$ZG" ] && [ -n "$ZC" ] || bad "zone create dg/dc: [$ZG] [$ZC]"
ZG=${ZG:-2}; ZC=${ZC:-3}
typewait "zone boot dg bg" 50
typewait "zone boot dc bg" 50
PG=$(clean | sed -n 's/^zone boot bg dg pid=\([0-9]*\)$/\1/p' | tail -1); PG=${PG:-1}
PC=$(clean | sed -n 's/^zone boot bg dc pid=\([0-9]*\)$/\1/p' | tail -1); PC=${PC:-2}
waitpre "zone bg end dc estado=cpu-stopped" 1 300 || bad "dc no llegó a cpu-stopped"
typewait "zone halt dg" 50
waitpre "zone bg end dg estado=halted" 1 100 || bad "dg no quedó halted"
sync_shell
typewait "zone destroy dg" 50
want "trace off" "trace off"
typewait "trace dump" 300
d=$(evs "trace dump")
printf '%s\n' "$d" | shape > /dev/null 2> "$TMP/shape.err" || bad "dump (c): $(head -3 "$TMP/shape.err")"
printf '%s\n' "$d" | awk -v PG="$PG" -v PC="$PC" -v ZG="$ZG" -v ZC="$ZC" '
function no(m) { print m > "/dev/stderr"; bad = 1 }
function pair(p, z) { return (p == 0 && z == 0) || (p == PG && z == ZG) || (p == PC && z == ZC) }
$3 == "switch" {
    if (!pair($5, $11)) no("switch: el que sale (pid " $5 ", zona " $11 ") no es un par válido: " $0)
    if (!pair($7, $9)) no("switch: el que entra (pid " $7 ", zona " $9 ") no es un par válido: " $0)
    if ($5 != 0 && $7 != 0) pp++
    nsw++
}
$3 == "zone-state" {
    if ($11 == ZG) g = g $7 ">" $9 " "
    else if ($11 == ZC) c = c $7 ">" $9 " "
    else no("zone-state de otra zona: " $0)
    if ($11 == ZC && $7 == 2 && $9 == 5 && $5 != 0) no("cpu-stopped lo causa el PIT (pid 0): " $0)
}
END {
    if (pp < 1) no("ningún switch de un proceso a otro (" nsw " switch)")
    if (g != "0>1 1>2 2>4 4>0 ") no("zone-state de dg: [" g "], esperaba create, boot, halt, destroy")
    if (c != "0>1 1>2 2>5 ") no("zone-state de dc: [" c "], esperaba create, boot, cpu-stopped")
    printf "%d switch (%d entre procesos), dg %s, dc %s\n", nsw, pp, g, c
    exit bad
}' > "$TMP/c.out" 2> "$TMP/c.err" || bad "(c) anillo: $(head -5 "$TMP/c.err" | tr '\n' '|')"
okif "(c) dg (zona $ZG, pid $PG) y dc (zona $ZC, pid $PC): $(cat "$TMP/c.out")"

# (d) Filtros antes de grabar. dz sigue creada (exited): se vuelve a arrancar.
want "trace clear" "trace clear"
want "trace filter zone $Z" "trace filter zone=$Z pid=- ev=-"
want "trace on" "trace on"
nend=$(countpre "zone bg end dz estado=exited")
typewait "zone boot dz bg" 50
waitpre "zone bg end dz estado=exited" $((nend + 1)) 100 || bad "dz (filtro de zona) no terminó"
sync_shell
typewait "exec dtz" 300
win "exec dtz" | grep -qx "dtz g ok" || bad "exec dtz (global): $(win 'exec dtz' | grep '^dtz' | tr '\n' '|')"
want "trace off" "trace off"
typewait "trace stat" 30
fz=$(statf "trace stat" filtered); rz=$(statf "trace stat" rec)
typewait "trace dump" 200
d=$(evs "trace dump")
nz=$(printf '%s\n' "$d" | grep -c .)
[ "$(printf '%s\n' "$d" | grep -vc " z $Z c [0-9]*\$")" = 0 ] || bad "filtro zone $Z: hay eventos de otra zona: $(printf '%s\n' "$d" | grep -v " z $Z c" | head -2 | tr '\n' '|')"
[ "$nz" -ge 10 ] && [ "$nz" = "$rz" ] || bad "filtro zone $Z: $nz eventos, rec=$rz"
[ "${fz:-0}" -gt 0 ] || bad "filtro zone $Z: filtered=$fz (exec dtz en la global tenía que filtrarse)"
okif "(d1) filtro zone $Z: $nz eventos, todos de la zona $Z; filtered=$fz (exec dtz de la global) no ocupó lugar"

want "trace filter off" "trace filter zone=- pid=- ev=-"
want "trace filter ev sys-exit,zone-state" "trace filter zone=- pid=- ev=sys-exit,zone-state"
want "trace clear" "trace clear"
want "trace on" "trace on"
typewait "exec dtz" 300
want "trace off" "trace off"
typewait "trace stat" 30
fe=$(statf "trace stat" filtered)
typewait "trace dump" 200
d=$(evs "trace dump")
ne=$(printf '%s\n' "$d" | grep -c ' sys-exit ')
[ "$(printf '%s\n' "$d" | grep -vc '^t [0-9]* \(sys-exit\|zone-state\) ')" = 0 ] || bad "filtro ev: hay otros tipos: $(printf '%s\n' "$d" | grep -v ' sys-exit \| zone-state ' | head -2 | tr '\n' '|')"
[ "$ne" -ge 10 ] || bad "filtro ev: $ne sys-exit"
[ "${fe:-0}" -ge "$ne" ] || bad "filtro ev: filtered=$fe, esperaba al menos los $ne sys-enter de dtz"
okif "(d2) filtro ev sys-exit,zone-state: $ne sys-exit y ningún otro tipo; filtered=$fe (los sys-enter, switch y zone-deny)"

want "trace filter off" "trace filter zone=- pid=- ev=-"
want "trace filter pid 1" "trace filter zone=- pid=1 ev=-"
want "trace clear" "trace clear"
want "trace on" "trace on"
nend=$(countpre "zone bg end dz estado=exited")
typewait "zone boot dz bg" 50
waitpre "zone bg end dz estado=exited" $((nend + 1)) 100 || bad "dz (filtro de pid) no terminó"
sync_shell
want "trace off" "trace off"
typewait "trace stat" 30
fp=$(statf "trace stat" filtered)
typewait "trace dump" 200
d=$(evs "trace dump")
np=$(printf '%s\n' "$d" | grep -c .)
[ "$(printf '%s\n' "$d" | grep -vc '^t [0-9]* [a-z-]* pid 1 ')" = 0 ] || bad "filtro pid 1: hay otro pid: $(printf '%s\n' "$d" | grep -v ' pid 1 ' | head -2 | tr '\n' '|')"
[ "$np" -ge 10 ] && [ "${fp:-0}" -gt 0 ] || bad "filtro pid 1: $np eventos, filtered=$fp (el switch y los zone-state del shell son pid 0)"
want "trace filter pid 0" "trace filter zone=- pid=0 ev=-"
want "trace clear" "trace clear"
want "trace on" "trace on"
nend=$(countpre "zone bg end dz estado=exited")
typewait "zone boot dz bg" 50
waitpre "zone bg end dz estado=exited" $((nend + 1)) 100 || bad "dz (filtro de pid 0) no terminó"
sync_shell
want "trace off" "trace off"
typewait "trace dump" 200
d=$(evs "trace dump")
n0=$(printf '%s\n' "$d" | grep -c .)
[ "$(printf '%s\n' "$d" | grep -vc '^t [0-9]* [a-z-]* pid 0 ')" = 0 ] || bad "filtro pid 0: hay otro pid"
[ "$n0" -ge 2 ] || bad "filtro pid 0: $n0 eventos (esperaba el switch shell -> dtz y el boot)"
printf '%s\n' "$d" | grep -q " zone-state pid 0 a 3 b 2 z $Z " || bad "filtro pid 0: falta el boot de dz (zone-state 3 -> 2, del shell)"
want "trace filter off" "trace filter zone=- pid=- ev=-"
okif "(d3) filtro pid 1: $np eventos, todos del pid 1, filtered=$fp; filtro pid 0 (el shell, no 'sin filtro'): $n0 eventos, todos del shell"

# (e) Desborde del anillo.
want "trace clear" "trace clear"
want "trace on" "trace on"
# Cada `traza ls` hace unas 500 syscalls (entrada y salida: ~1000 registros).
typewait "traza ls" 300
typewait "traza ls" 300
want "trace off" "trace off"
typewait "trace stat" 30
rec=$(statf "trace stat" rec); dr=$(statf "trace stat" dropped); us=$(statf "trace stat" used)
[ "${rec:-0}" -gt 1024 ] || bad "desborde: rec=$rec, esperaba más de 1024"
[ "$us" = "1024/1024" ] || bad "desborde: used=$us"
[ "${dr:-x}" = "$(( ${rec:-0} - 1024 ))" ] || bad "desborde: dropped=$dr, esperaba rec - 1024 = $(( ${rec:-0} - 1024 ))"
win "trace stat" | grep -q ' nested=0 ' || bad "desborde: nested no es 0: $(win 'trace stat')"
typewait "trace dump" 600
d=$(evs "trace dump")
n=$(printf '%s\n' "$d" | shape 2> "$TMP/shape.err") || bad "desborde, dump: $(head -3 "$TMP/shape.err" | tr '\n' '|')"
[ "$n" = 1024 ] || bad "desborde: el dump trajo $n líneas, esperaba 1024"
win "trace dump" | grep -qx "trace end n 1024 lost $dr" || bad "desborde: falta 'trace end n 1024 lost $dr'"
typewait "trace dump 5" 60
[ "$(evs 'trace dump 5' | grep -c .)" = 5 ] || bad "trace dump 5 no trajo 5"
[ "$(evs 'trace dump 5' | tail -1)" = "$(printf '%s\n' "$d" | tail -1)" ] || bad "trace dump 5 no termina en el último"
okif "(e) desborde: rec=$rec dropped=$dr (= rec - 1024) nested=0 used=$us; las 1024 que quedan, completas y en orden; dump 5 = las últimas 5"

# (f) Bordes del comando y de las syscalls.
want "trace on nosuch" "trace bad probe"
want "trace filter ev nosuch" "trace fail -72 sonda-inexistente"
want "trace filter ev sys-enter,,pit" "trace fail -22 argumento"
want "trace filter ev sys-enter," "trace fail -22 argumento"
want "trace filter ev" "trace fail -22 argumento"
want "trace filter ev pit extra" "trace fail -22 argumento"
want "trace filter zone 9" "trace fail -71 zona-inexistente"
want "trace filter zone 7" "trace fail -71 zona-inexistente"
want "trace filter zone -1" "trace fail -71 zona-inexistente"
want "trace filter zone x" "trace fail -22 argumento"
want "trace filter zone" "trace fail -22 argumento"
want "trace filter pid -3" "trace fail -22 argumento"
want "trace filter pid 2x" "trace fail -22 argumento"
want "trace filter nada" "trace fail -22 argumento"
want "trace filter off x" "trace fail -22 argumento"
want "trace filter" "trace filter zone=- pid=- ev=-"
want "trace dump 0" "trace fail -22 argumento"
want "trace dump -4" "trace fail -22 argumento"
want "trace dump x" "trace fail -22 argumento"
typewait "trace dump 99999999999999999999" 600
win "trace dump 99999999999999999999" | grep -qx "trace end n 1024 lost $dr" || bad "dump enorme: no trajo las 1024: $(win 'trace dump 99999999999999999999' | tail -1)"
want "trace nada" "trace bad cmd"
want "trace stat" "trace stat off rec=$rec dropped=$dr nested=0 filtered=0 used=1024/1024 zone=- pid=- ev=-"
typewait "exec dtz" 300
win "exec dtz" | grep -qx "dtz g ok" || bad "exec dtz (bordes de 23 y 24): $(win 'exec dtz' | grep '^dtz' | tr '\n' '|')"
typewait "traza ptr" 100
win "traza ptr" | grep -qx "ptr ok" || bad "traza ptr: $(win 'traza ptr' | tr '\n' '|')"
want "trace on zone-deny" "trace on zone-deny"
want "trace on" "trace on"
want "trace clear" "trace clear"
typewait "traza zone $Z" 100
win "traza zone $Z" | grep -qx "traza zone 0 deny -70" || bad "traza zone $Z: $(win "traza zone $Z" | tr '\n' '|')"
want "trace off" "trace off"
typewait "trace dump" 60
evs "trace dump" | grep -q " zone-deny pid 1 a 23 b 5 z $Z " || bad "traza zone $Z: falta zone-deny a 23 b 5 en la zona $Z"
okif "(f) bordes: -72 sonda, -71 zona, -22 argumento (pid negativo, listas, dump 0/-4/x), dump enorme = todo, el filtro no cambió; dtz g ok (23/24: -22, -14, -71, -72; estado intacto); traza ptr ok; desde una zona -70 (no -1 de la máscara)"

typewait "echo vivo" 30
clean | grep -qx "vivo" || bad "el shell no respondió al final"
clean | grep -q "user killed\|zone leak" && bad "un proceso murió por un fallo o hubo una fuga: $(clean | grep 'user killed\|zone leak' | head -2 | tr '\n' '|')"
okif "shell vivo, nadie muerto por un fallo, sin fugas"

if [ "$NFAIL" -gt 0 ]; then
    echo "FAIL: qemu_dtrace_test: $NFAIL fallas"
    exit 1
fi
exit 0
