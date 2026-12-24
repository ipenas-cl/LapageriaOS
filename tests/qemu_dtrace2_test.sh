#!/usr/bin/env bash
# DTRACE-02: agregaciones en vivo del trazador y ráfaga de entrada por el
# teclado PS/2, en su propio QEMU (docs/trace.md). Todo se maneja con el
# comando `trace` del shell (zona global); los programas de prueba son dag
# (src/user/dag.lap) y dtz (src/user/dtz.lap), los dos de `trace plant`.
#
#   (a) estado inicial: `trace agg` con las 21 sondas y las 8 zonas en 0,
#       `trace agg hist` vacío (min=- max=-) con los 24 cubos log2 y sus rangos.
#   (r) ráfaga de entrada (diagnóstico de `vesion`, ver tests/qemu_mon.sh):
#       r1 seis comandos tecleados en bloques por una sola conexión al monitor,
#          cada línea llega entera y cada comando contesta lo suyo;
#       r2 tecleo anticipado durante `spin` (el shell no lee) con las sondas
#          pit e irq-kbd prendidas (carga de interrupciones): las tres líneas
#          corren enteras al terminar el spin;
#       r3 contabilidad: kbd_chars sube exactamente lo tecleado, kbd_lost = 0 y
#          kbd_irqs = 2 por tecla (make y break, +-1 por el break del último
#          ret);
#       r4 desborde a propósito de la cola de 128 durante `spin`: 140 teclas,
#          127 entran, kbd_lost sube exactamente 13 (la pérdida nunca es
#          silenciosa).
#   (b) dag en una zona (sys-enter, sys-exit, switch, zone-state y zone-deny):
#       `trace agg` = lo que hay en el anillo por sonda, por zona, por (sonda,
#       zona) y por (syscall, zona); `trace agg hist` = el histograma que sale
#       de emparejar en el dump cada sys-enter con su sys-exit (mismo pid y nr)
#       y tomar el log2 del delta de la marca de ciclos: cubo por cubo, n, sum,
#       min, max y unmatched. dag desde la zona: ops 9 y 10 de la syscall 23,
#       todas -70 (TRACE_E_DENIED), con su zone-deny; las agregaciones no se
#       vaciaron.
#   (c) `trace clear` vacía el anillo y no las agregaciones; `trace agg clear`
#       vacía las agregaciones y no el anillo (rec y dump iguales).
#   (d) maestro y filtros: con `trace off`, correr programas no mueve nada;
#       filtro de zona (solo esa zona en agg zone, la global filtrada), de pid
#       (todo del pid, hist = pares del dump) y de sonda (`ev sys-exit`: sin
#       sys-enter no hay pares, hist vacío y unmatched = sys-exit).
#   (e) dag en la global (`exec dag`, maestro apagado): bordes de las ops 9 y 10
#       con su código (-22, -71, -72, -73), su foto = `trace agg` y `trace agg
#       hist`, op 10 vacía las agregaciones y deja el anillo.
#   (f) bordes del comando: `trace agg nada`, `trace agg hist x` -> -22.
#
# Cada comprobación que falla deja una línea FAIL y la prueba sigue; termina en
# 1 si hubo alguna. Si el shell deja de contestar, termina ahí.
# Uso: tests/qemu_dtrace2_test.sh [imagen]. Necesita qemu-system-x86_64 y socat.
# DTRACE2_SERIAL=ruta guarda el serial.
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
trap 'stop_qemu; if [ -n "${DTRACE2_SERIAL:-}" ]; then tr -d "\r" < "$SERIAL" > "$DTRACE2_SERIAL"; fi; rm -rf "$TMP"' EXIT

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

. "$(dirname "$0")/qemu_mon.sh"
keyname() {
    case "$1" in " ") echo spc ;; "-") echo minus ;; "/") echo slash ;; ".") echo dot ;; "=") echo equal ;; ",") echo comma ;; *) echo "$1" ;; esac
}
typeline() {
    local s=$1 i
    for ((i = 0; i < ${#s}; i++)); do
        mon "sendkey $(keyname "${s:i:1}")"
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
countpre() { clean | grep -c -- "^$1\( \|\$\)" || true; }
waitpre() {
    local i
    for i in $(seq "$3"); do
        if [ "$(countpre "$1")" -ge "$2" ]; then return 0; fi
        sleep 0.1
    done
    return 1
}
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
want() {
    local i
    typewait "$1" "${3:-50}"
    for i in $(seq 20); do
        win "$1" | grep -qx -- "$2" && return 0
        sleep 0.1
    done
    bad "'$1' debía dar '$2': $(win "$1" | tr '\n' '|' | cut -c1-300)"
}
mf() {
    local f=$1 l
    shift
    typewait "fs rm $f" 30
    for l in "$@"; do
        typewait "fs append $f $l" 30
    done
}
evs() { win "$1" | grep '^t '; }
statf() { win "$1" | grep '^trace stat ' | tail -1 | tr ' ' '\n' | sed -n "s/^$2=//p"; }
# Corre `trace agg` y `trace agg hist` y deja la salida en $TMP/$1.agg y $TMP/$1.hist.
snap() {
    typewait "trace agg" 100
    win "trace agg" > "$TMP/$1.agg"
    typewait "trace agg hist" 100
    win "trace agg hist" > "$TMP/$1.hist"
}
# Campo k=v de la primera línea de un archivo de hist o de la línea end de agg.
hfield() { head -1 "$1" | tr ' ' '\n' | sed -n "s/^$2=//p"; }
afield() { grep '^trace agg end ' "$1" | tr ' ' '\n' | sed -n "s/^$2=//p"; }
# agg vacío: 21 sondas, 8 zonas en 0, sin celdas pz/sys, end en 0.
agg_zero() {
    local f=$1
    [ "$(grep -c '^agg probe [a-z-]* 0$' "$f")" = 21 ] || return 1
    [ "$(grep -c '^agg zone [0-7] 0$' "$f")" = 8 ] || return 1
    grep -q '^agg \(pz\|sys\) ' "$f" && return 1
    grep -qx 'trace agg end probes=0 zones=0 zbad=0' "$f" || return 1
    return 0
}
# hist vacío y con los 24 rangos log2 bien escritos.
hist_shape() {
    awk '
    function no(m) { print m > "/dev/stderr"; bad = 1 }
    NR == 1 { next }
    /^trace agg hist end$/ { end = 1; next }
    {
        b = NR - 2
        lo = (b == 0) ? "0" : sprintf("%d", 2 ^ b)
        hi = (b == 23) ? "inf" : sprintf("%d", 2 ^ (b + 1))
        if ($1 != "hist" || $2 != b || $3 != "[" lo "," hi ")" || $4 !~ /^[0-9]+$/) no("cubo " b " mal escrito: " $0)
        s += $4; nb++
    }
    END { if (nb != 24 || !end) no("cubos: " nb ", fin: " end); print s + 0; exit bad }' "$1"
}
# Histograma esperado a partir de un dump: cada sys-enter con el siguiente
# sys-exit del mismo pid y el mismo nr; delta = c(exit) - c(enter), cubo log2.
# Imprime la primera línea de `trace agg hist` y las 24 líneas `hist`.
hist_from_dump() {
    awk '
    $3 == "sys-enter" { pv[$5] = 1; pnr[$5] = $7; pc[$5] = $13; next }
    $3 == "sys-exit" {
        p = $5
        if (pv[p] == 1 && pnr[p] == $7) {
            pv[p] = 0
            d = $13 - pc[p]
            if (d < 0) { neg++; next }
            b = 0; v = d
            while (v >= 2 && b < 23) { v = int(v / 2); b++ }
            h[b]++
            if (n == 0 || d < mn) mn = d
            if (n == 0 || d > mx) mx = d
            n++; sum += d
        } else unm++
    }
    END {
        if (n > 0) printf "trace agg hist n=%d sum=%.0f min=%.0f max=%.0f unmatched=%d neg=%d\n", n, sum, mn, mx, unm, neg
        else printf "trace agg hist n=0 sum=0 min=- max=- unmatched=%d neg=%d\n", unm, neg
        for (b = 0; b < 24; b++) {
            lo = (b == 0) ? "0" : sprintf("%d", 2 ^ b)
            hi = (b == 23) ? "inf" : sprintf("%d", 2 ^ (b + 1))
            printf "hist %d [%s,%s) %d\n", b, lo, hi, h[b] + 0
        }
        print "trace agg hist end"
    }'
}
# `trace agg` esperado a partir de un dump (mismo formato y orden).
agg_from_dump() {
    awk -v names="$NAMES" '
    BEGIN { np = split(names, nn, " "); for (i = 1; i <= np; i++) id[nn[i]] = i - 1 }
    {
        p[$3]++; z[$11]++; pz[id[$3] * 8 + $11]++; tot++
        if ($3 == "sys-enter") { nr = ($7 >= 0 && $7 < 64) ? $7 : 64; sy[nr * 8 + $11]++ }
    }
    END {
        print "trace agg begin"
        for (i = 1; i <= np; i++) printf "agg probe %s %d\n", nn[i], p[nn[i]] + 0
        for (i = 0; i < 8; i++) printf "agg zone %d %d\n", i, z[i] + 0
        for (k = 0; k < np * 8; k++) if (pz[k] > 0) printf "agg pz %s %d %d\n", nn[int(k / 8) + 1], k % 8, pz[k]
        for (k = 0; k < 65 * 8; k++) if (sy[k] > 0) {
            if (int(k / 8) == 64) printf "agg sys other %d %d\n", k % 8, sy[k]
            else printf "agg sys %d %d %d\n", int(k / 8), k % 8, sy[k]
        }
        printf "trace agg end probes=%d zones=%d zbad=0\n", tot, tot
    }'
}
NAMES="sys-enter sys-exit switch pf pit pg-alloc pg-free blk-read blk-write net-rx net-tx irq-kbd irq-net udp-rx udp-tx tcp-state tcp-retx tcp-rst zone-switch zone-deny zone-state"

# ---- Ráfaga de teclas -------------------------------------------------
# Las teclas salen en bloques de BURST_CHUNK por una sola conexión al monitor,
# con hold de BURST_HOLD ms, y una pausa de BURST_PACE s entre bloques (la cola
# de entrada de QEMU es corta: un bloque grande se perdería en QEMU, antes del
# guest). Solo minúsculas, dígitos y espacio: 2 scancodes por tecla.
BURST_CHUNK=${BURST_CHUNK:-8}
BURST_HOLD=${BURST_HOLD:-5}
BURST_PACE=${BURST_PACE:-0.1}
BURST_KEYS=0
burst_flush() {
    if [ -n "$BURST_BUF" ]; then
        mon "${BURST_BUF%$'\n'}"
        BURST_BUF=""
        BURST_N=0
        sleep "$BURST_PACE"
    fi
}
burst_key() {
    BURST_BUF+="sendkey $1 $BURST_HOLD"$'\n'
    BURST_N=$((BURST_N + 1))
    BURST_KEYS=$((BURST_KEYS + 1))
    [ "$BURST_N" -ge "$BURST_CHUNK" ] && burst_flush
    return 0
}
# burst [-n] línea...: teclea las líneas, cada una con su ret (-n: sin ret).
burst() {
    local noret=0 line i
    BURST_BUF=""; BURST_N=0
    if [ "$1" = "-n" ]; then noret=1; shift; fi
    for line in "$@"; do
        for ((i = 0; i < ${#line}; i++)); do burst_key "$(keyname "${line:i:1}")"; done
        [ "$noret" = 1 ] || burst_key ret
    done
    burst_flush
}
# kbd_irqs, kbd_chars y kbd_lost de la última corrida de `irqs`.
irqs_now() {
    typewait "irqs" 50
    local w
    w=$(win "irqs")
    KI=$(printf '%s\n' "$w" | sed -n 's/^kbd_irqs \([0-9][0-9]*\)$/\1/p')
    KC=$(printf '%s\n' "$w" | sed -n 's/^kbd_chars \([0-9][0-9]*\)$/\1/p')
    KL=$(printf '%s\n' "$w" | sed -n 's/^kbd_lost \([0-9][0-9]*\)$/\1/p')
    if [ -z "$KI" ] || [ -z "$KC" ] || [ -z "$KL" ]; then
        bad "irqs sin kbd_irqs/kbd_chars/kbd_lost: $(printf '%s' "$w" | tr '\n' '|')"
        KI=${KI:-0}; KC=${KC:-0}; KL=${KL:-0}
    fi
}
# La línea `lapageria> <cmd>` aparece entera y después la respuesta $2.
replied() {
    clean | awk -v c="lapageria> $1" -v w="$2" 'f && index($0, w) { ok = 1; exit } $0 == c { f = 1 } END { exit !ok }'
}
waitfor() {
    local i
    for i in $(seq "$2"); do
        clean | grep -qx -- "$1" && return 0
        sleep 0.1
    done
    return 1
}

start_qemu
for _ in $(seq 150); do grep -q "lapageria> " "$SERIAL" 2>/dev/null && break; sleep 0.2; done
grep -q "lapageria> " "$SERIAL" || fail "no shell prompt"

typewait "fs format" 50
want "trace plant" "trace plant ok" 100
typewait "fs mkdir /m" 30
mf /m/da "name=da" "program=dag" "mem=32" "syscalls=1,3,5"

# (a) Estado inicial.
snap a
agg_zero "$TMP/a.agg" || bad "trace agg inicial no está en 0: $(tr '\n' '|' < "$TMP/a.agg" | cut -c1-300)"
grep -qx 'trace agg hist n=0 sum=0 min=- max=- unmatched=0 neg=0' "$TMP/a.hist" || bad "trace agg hist inicial: $(head -1 "$TMP/a.hist")"
hs=$(hist_shape "$TMP/a.hist" 2> "$TMP/hs.err") || bad "trace agg hist inicial: $(head -3 "$TMP/hs.err" | tr '\n' '|')"
[ "${hs:-x}" = 0 ] || bad "trace agg hist inicial: cubos suman $hs"
okif "(a) inicial: trace agg con 21 sondas y 8 zonas en 0; trace agg hist n=0 min=- max=- con los 24 cubos [0,2) [2,4) ... [8388608,inf)"

# (r) Ráfaga de entrada.
irqs_now
KI0=$KI; KC0=$KC; KL0=$KL
[ "$KL0" = 0 ] || bad "kbd_lost=$KL0 antes de la ráfaga"
R1=("echo burst1 abcdefghijklmnopqrstuvwxyz 0123456789" "add 12345 67890" "mul 7 6"
    "echo burst2 thequickbrownfoxjumpsoverthelazydog" "version" "echo burst3 zyxwvutsrqponmlkjihgfedcba")
R1W=("burst1 abcdefghijklmnopqrstuvwxyz 0123456789" "80235" "42"
     "burst2 thequickbrownfoxjumpsoverthelazydog" "Copihue" "burst3 zyxwvutsrqponmlkjihgfedcba")
BURST_KEYS=0
before=$(prompts)
burst "${R1[@]}"
for _ in $(seq 100); do [ "$(prompts)" -ge $((before + ${#R1[@]})) ] && break; sleep 0.1; done
nk1=$BURST_KEYS
for i in "${!R1[@]}"; do
    replied "${R1[$i]}" "${R1W[$i]}" || bad "ráfaga: '${R1[$i]}' no llegó entera o no dio '${R1W[$i]}'"
done
okif "(r1) ráfaga de ${#R1[@]} comandos ($nk1 teclas en bloques de $BURST_CHUNK, hold ${BURST_HOLD} ms): cada línea entera y su respuesta"

want "trace on pit" "trace on pit"
want "trace on irq-kbd" "trace on irq-kbd"
R2=("echo ahead1 abcdefghij0123456789" "add 1000 2345" "echo ahead2 qwertyuiopasdfghjklzxcvbnm")
R2W=("ahead1 abcdefghij0123456789" "3345" "ahead2 qwertyuiopasdfghjklzxcvbnm")
nspin=$(countpre "spin fin")
typeline "spin 400"
waitpre "spin begin" 1 50 || bad "spin no empezó"
BURST_KEYS=0
burst "${R2[@]}"
nk2=$BURST_KEYS
waitpre "spin fin" $((nspin + 1)) 100 || bad "spin no terminó"
for _ in $(seq 100); do waitfor "${R2W[2]}" 1 && break; sleep 0.1; done
for i in "${!R2[@]}"; do
    replied "${R2[$i]}" "${R2W[$i]}" || bad "tecleo anticipado: '${R2[$i]}' no llegó entera o no dio '${R2W[$i]}'"
done
want "trace off pit" "trace off pit"
want "trace off irq-kbd" "trace off irq-kbd"
typewait "trace count" 50
pit=$(win "trace count" | sed -n 's/^probe pit \([0-9]*\)$/\1/p')
ikb=$(win "trace count" | sed -n 's/^probe irq-kbd \([0-9]*\)$/\1/p')
[ "${pit:-0}" -ge 100 ] && [ "${ikb:-0}" -ge $((2 * nk2)) ] || bad "carga de interrupciones: pit=$pit irq-kbd=$ikb (esperaba pit >= 100 e irq-kbd >= $((2 * nk2)))"
okif "(r2) tecleo anticipado durante spin 400 con pit e irq-kbd prendidas (pit=$pit, irq-kbd=$ikb): $nk2 teclas, las ${#R2[@]} líneas enteras"

# Contabilidad: desde el primer irqs se teclearon (r1) + "trace on pit" ... +
# "spin 400" + (r2) + los comandos de trace + "irqs". Se cuentan con lenline.
TYPED=0
lenline() { TYPED=$((TYPED + ${#1} + 1)); }
for l in "${R1[@]}"; do lenline "$l"; done
for l in "trace on pit" "trace on irq-kbd" "spin 400"; do lenline "$l"; done
for l in "${R2[@]}"; do lenline "$l"; done
for l in "trace off pit" "trace off irq-kbd" "trace count" "irqs"; do lenline "$l"; done
irqs_now
dc=$((KC - KC0)); di=$((KI - KI0)); dl=$((KL - KL0))
[ "$dc" = "$TYPED" ] || bad "kbd_chars subió $dc, se teclearon $TYPED caracteres"
[ "$dl" = 0 ] || bad "kbd_lost subió $dl"
[ "$di" -ge $((2 * TYPED - 1)) ] && [ "$di" -le $((2 * TYPED + 1)) ] || bad "kbd_irqs subió $di, esperaba 2 x $TYPED (+-1)"
okif "(r3) $TYPED caracteres tecleados = kbd_chars +$dc, kbd_lost +$dl, kbd_irqs +$di (2 por tecla): 0 caracteres perdidos; reintentos de conexión al monitor: $MON_RETRIES"

# Desborde a propósito: 140 teclas sin ret con el shell en spin; la cola guarda 127.
KC0=$KC; KL0=$KL
nspin=$(countpre "spin fin")
typeline "spin 500"
waitpre "spin begin" 2 50 || bad "spin 500 no empezó"
BURST_KEYS=0
burst -n "$(printf 'a%.0s' $(seq 140))"
nk4=$BURST_KEYS
waitpre "spin fin" $((nspin + 1)) 100 || bad "spin 500 no terminó"
sleep 0.5
typewait "" 50
irqs_now
dc=$((KC - KC0)); dl=$((KL - KL0))
# kbd_chars: "spin 500\n", 127 de las 140, el ret suelto y "irqs\n".
[ "$dl" = $((nk4 - 127)) ] || bad "desborde: kbd_lost subió $dl, esperaba $((nk4 - 127))"
[ "$dc" = $((9 + 127 + 1 + 5)) ] || bad "desborde: kbd_chars subió $dc, esperaba $((9 + 127 + 1 + 5))"
okif "(r4) desborde a propósito: $nk4 teclas con el shell en spin, entraron 127 y kbd_lost subió $dl (contado, no silencioso)"

# (b) dag en una zona.
want "trace off" "trace off"
for p in sys-enter sys-exit switch zone-state zone-deny; do want "trace on $p" "trace on $p"; done
want "trace clear" "trace clear"
want "trace agg clear" "trace agg clear"
want "trace on" "trace on"
typewait "zone create /m/da" 50
Z=$(win "zone create /m/da" | sed -n 's/^zone created \([0-9]*\) da defined$/\1/p')
[ -n "$Z" ] || bad "zone create /m/da: $(win 'zone create /m/da' | tr '\n' '|')"
Z=${Z:-1}
bootz() {
    local nend
    nend=$(countpre "zone bg end da estado=exited")
    typewait "zone boot da bg" 50
    waitpre "zone bg end da estado=exited" $((nend + 1)) 100 || bad "da no terminó: $(clean | tail -5 | tr '\n' '|')"
    sync_shell
    P=$(clean | sed -n 's/^zone boot bg da pid=\([0-9]*\)$/\1/p' | tail -1)
    P=${P:-1}
}
bootz
want "trace off" "trace off"
clean | grep -qx "dag z $P 1111111" || bad "dag en la zona: falta 'dag z $P 1111111': $(clean | grep '^dag' | tr '\n' '|')"
clean | grep -qx "dag z ok" || bad "dag en la zona no dio 'dag z ok'"
typewait "trace stat" 30
rec=$(statf "trace stat" rec)
typewait "trace dump" 200
evs "trace dump" > "$TMP/b.dump"
nd=$(grep -c . "$TMP/b.dump")
[ "$nd" = "$rec" ] && [ "${rec:-0}" -gt 10 ] && [ "${rec:-0}" -lt 1024 ] || bad "(b) dump trajo $nd, rec=$rec (esperaba 10 < rec < 1024)"
snap b
agg_from_dump < "$TMP/b.dump" > "$TMP/b.agg.want"
diff "$TMP/b.agg.want" "$TMP/b.agg" > "$TMP/b.agg.diff" || bad "(b) trace agg no es lo del anillo: $(head -6 "$TMP/b.agg.diff" | tr '\n' '|')"
hist_from_dump < "$TMP/b.dump" > "$TMP/b.hist.want"
diff "$TMP/b.hist.want" "$TMP/b.hist" > "$TMP/b.hist.diff" || bad "(b) trace agg hist no es el del dump: $(head -6 "$TMP/b.hist.diff" | tr '\n' '|')"
hn=$(hfield "$TMP/b.hist" n)
[ "${hn:-0}" -ge 5 ] || bad "(b) hist n=$hn, esperaba al menos 5 pares"
[ "$(hfield "$TMP/b.hist" unmatched)" = 0 ] || bad "(b) unmatched no es 0: $(head -1 "$TMP/b.hist")"
hs=$(hist_shape "$TMP/b.hist" 2> "$TMP/hs.err") || bad "(b) hist: $(head -3 "$TMP/hs.err" | tr '\n' '|')"
[ "${hs:-x}" = "$hn" ] || bad "(b) los cubos suman $hs, n=$hn"
grep -qx "agg sys 23 $Z 8" "$TMP/b.agg" || bad "(b) falta 'agg sys 23 $Z 8' (op 4 y las 7 de agregación): $(grep '^agg sys' "$TMP/b.agg" | tr '\n' '|')"
grep -qx "agg pz zone-deny $Z 8" "$TMP/b.agg" || bad "(b) falta 'agg pz zone-deny $Z 8'"
[ "$(grep -c " sys-exit pid $P a 23 b -70 z $Z " "$TMP/b.dump")" = 8 ] || bad "(b) sys-exit de la 23 con -70: $(grep -c " sys-exit pid $P a 23 b -70 " "$TMP/b.dump"), esperaba 8"
[ "$(afield "$TMP/b.agg" probes)" = "$rec" ] || bad "(b) probes=$(afield "$TMP/b.agg" probes) y rec=$rec"
okif "(b) dag en la zona $Z (pid $P): trace agg = el anillo ($rec eventos por sonda, zona, sonda/zona y syscall/zona), hist = pares del dump (n=$hn, $(head -1 "$TMP/b.hist" | cut -d' ' -f5-7)); ops 9 y 10 desde la zona: -70 x7 con zone-deny, las agregaciones no se vaciaron"

# (c) trace clear no toca las agregaciones; trace agg clear no toca el anillo.
want "trace clear" "trace clear"
want "trace stat" "trace stat off rec=0 dropped=0 nested=0 filtered=0 used=0/1024 zone=- pid=- ev=-"
snap c1
diff "$TMP/b.agg" "$TMP/c1.agg" > /dev/null || bad "(c) trace clear cambió trace agg"
diff "$TMP/b.hist" "$TMP/c1.hist" > /dev/null || bad "(c) trace clear cambió trace agg hist"
want "trace on" "trace on"
typewait "exec dtz" 300
want "trace off" "trace off"
typewait "trace stat" 30
r2=$(statf "trace stat" rec)
[ "${r2:-0}" -gt 0 ] || bad "(c) exec dtz no grabó nada"
want "trace agg clear" "trace agg clear"
want "trace stat" "trace stat off rec=$r2 dropped=0 nested=0 filtered=0 used=$r2/1024 zone=- pid=- ev=-"
typewait "trace dump" 200
[ "$(evs 'trace dump' | grep -c .)" = "$r2" ] || bad "(c) trace agg clear tocó el anillo: dump con $(evs 'trace dump' | grep -c .), rec=$r2"
snap c2
agg_zero "$TMP/c2.agg" || bad "(c) trace agg clear no dejó todo en 0"
grep -qx 'trace agg hist n=0 sum=0 min=- max=- unmatched=0 neg=0' "$TMP/c2.hist" || bad "(c) hist tras clear: $(head -1 "$TMP/c2.hist")"
okif "(c) trace clear vacía el anillo y deja las agregaciones; trace agg clear las vacía y deja el anillo (rec=$r2, dump de $r2)"

# (d) Maestro y filtros.
# d1: con datos en las agregaciones, maestro apagado: un programa no mueve nada.
want "trace on" "trace on"
bootz
want "trace off" "trace off"
snap d1a
d1p=$(afield "$TMP/d1a.agg" probes)
[ "${d1p:-0}" -gt 0 ] 2>/dev/null || bad "(d1) sin datos antes de apagar (probes=$d1p)"
typewait "exec dtz" 300
bootz
snap d1b
diff "$TMP/d1a.agg" "$TMP/d1b.agg" > /dev/null || bad "(d1) con trace off cambió trace agg"
diff "$TMP/d1a.hist" "$TMP/d1b.hist" > /dev/null || bad "(d1) con trace off cambió trace agg hist"
okif "(d1) maestro apagado: exec dtz y dag en la zona no mueven trace agg ni el hist ($(afield "$TMP/d1a.agg" probes) eventos)"

# d2: filtro de zona. La global (exec dtz) queda filtrada.
want "trace filter zone $Z" "trace filter zone=$Z pid=- ev=-"
want "trace clear" "trace clear"
want "trace agg clear" "trace agg clear"
want "trace on" "trace on"
bootz
typewait "exec dtz" 300
want "trace off" "trace off"
want "trace filter off" "trace filter zone=- pid=- ev=-"
typewait "trace stat" 30
rz=$(statf "trace stat" rec); fz=$(statf "trace stat" filtered)
typewait "trace dump" 200
evs "trace dump" > "$TMP/d2.dump"
snap d2
agg_from_dump < "$TMP/d2.dump" > "$TMP/d2.agg.want"
diff "$TMP/d2.agg.want" "$TMP/d2.agg" > "$TMP/d2.diff" || bad "(d2) trace agg no es el anillo filtrado: $(head -4 "$TMP/d2.diff" | tr '\n' '|')"
hist_from_dump < "$TMP/d2.dump" | diff - "$TMP/d2.hist" > /dev/null || bad "(d2) hist no es el de los pares del dump filtrado"
grep -qx "agg zone $Z $rz" "$TMP/d2.agg" || bad "(d2) agg zone $Z no es rec=$rz"
[ "$(grep -c '^agg zone [0-7] 0$' "$TMP/d2.agg")" = 7 ] || bad "(d2) hay otra zona con eventos: $(grep '^agg zone' "$TMP/d2.agg" | tr '\n' '|')"
[ "${fz:-0}" -gt 0 ] || bad "(d2) filtered=$fz: exec dtz de la global tenía que filtrarse"
okif "(d2) filtro zone $Z: agg zone $Z = rec = $rz, las otras 7 en 0, filtered=$fz no entró; hist = pares de la zona"

# d3: filtro de pid (el que tendrá da: el mismo de antes).
want "trace filter pid $P" "trace filter zone=- pid=$P ev=-"
want "trace clear" "trace clear"
want "trace agg clear" "trace agg clear"
want "trace on" "trace on"
P0=$P
bootz
want "trace off" "trace off"
want "trace filter off" "trace filter zone=- pid=- ev=-"
[ "$P" = "$P0" ] || bad "(d3) da tuvo el pid $P, no $P0"
typewait "trace dump" 200
evs "trace dump" > "$TMP/d3.dump"
np=$(grep -c . "$TMP/d3.dump")
[ "$(grep -vc "^t [0-9]* [a-z-]* pid $P " "$TMP/d3.dump")" = 0 ] || bad "(d3) hay eventos de otro pid"
snap d3
agg_from_dump < "$TMP/d3.dump" | diff - "$TMP/d3.agg" > /dev/null || bad "(d3) trace agg no es el anillo filtrado por pid"
hist_from_dump < "$TMP/d3.dump" | diff - "$TMP/d3.hist" > /dev/null || bad "(d3) hist no es el de los pares del pid $P"
d3n=$(hfield "$TMP/d3.hist" n)
[ "$np" -ge 10 ] && [ "${d3n:-0}" -ge 5 ] 2>/dev/null || bad "(d3) $np eventos, hist n=$(hfield "$TMP/d3.hist" n)"
okif "(d3) filtro pid $P: $np eventos, trace agg y hist (n=$(hfield "$TMP/d3.hist" n)) = los del pid"

# d4: filtro de sonda sys-exit: sin sys-enter no hay pares.
want "trace filter ev sys-exit" "trace filter zone=- pid=- ev=sys-exit"
want "trace clear" "trace clear"
want "trace agg clear" "trace agg clear"
want "trace on" "trace on"
bootz
want "trace off" "trace off"
want "trace filter off" "trace filter zone=- pid=- ev=-"
snap d4
nx=$(sed -n 's/^agg probe sys-exit \([0-9]*\)$/\1/p' "$TMP/d4.agg")
grep -qx 'agg probe sys-enter 0' "$TMP/d4.agg" || bad "(d4) hay sys-enter con el filtro ev sys-exit"
[ "${nx:-0}" -ge 5 ] || bad "(d4) sys-exit=$nx"
[ "$(afield "$TMP/d4.agg" probes)" = "$nx" ] || bad "(d4) hay otras sondas: probes=$(afield "$TMP/d4.agg" probes)"
grep -qx "trace agg hist n=0 sum=0 min=- max=- unmatched=$nx neg=0" "$TMP/d4.hist" || bad "(d4) hist: $(head -1 "$TMP/d4.hist"), esperaba n=0 unmatched=$nx"
okif "(d4) filtro ev sys-exit: $nx sys-exit, 0 sys-enter, hist n=0 y unmatched=$nx (sin entrada no hay latencia)"

# (e) dag en la global, maestro apagado: bordes de las ops 9 y 10 y su foto.
want "trace clear" "trace clear"
want "trace agg clear" "trace agg clear"
want "trace on" "trace on"
bootz
want "trace off" "trace off"
typewait "trace stat" 30
re=$(statf "trace stat" rec)
snap e1
typewait "exec dag" 300
ew=$(win "exec dag")
printf '%s\n' "$ew" | grep -qx "dag g ok" || bad "(e) exec dag: $(printf '%s\n' "$ew" | grep '^dag' | tr '\n' '|')"
printf '%s\n' "$ew" | grep -q '^dag g [01]*0' && bad "(e) exec dag con un 0: $(printf '%s\n' "$ew" | grep '^dag g [01]' | head -1)"
foto=$(printf '%s\n' "$ew" | sed -n 's/^dag g agg \([0-9 ]*\)$/\1/p')
wfoto="$(afield "$TMP/e1.agg" probes) $(afield "$TMP/e1.agg" zones) $(hfield "$TMP/e1.hist" n) $(hfield "$TMP/e1.hist" n)"
[ "$foto" = "$wfoto" ] || bad "(e) la foto de dag [$foto] no es la de trace agg [$wfoto]"
snap e2
agg_zero "$TMP/e2.agg" || bad "(e) op 10 desde la global no vació trace agg"
grep -qx 'trace agg hist n=0 sum=0 min=- max=- unmatched=0 neg=0' "$TMP/e2.hist" || bad "(e) hist tras op 10: $(head -1 "$TMP/e2.hist")"
want "trace stat" "trace stat off rec=$re dropped=0 nested=0 filtered=0 used=$re/1024 zone=- pid=- ev=-"
okif "(e) exec dag (global): bordes de las ops 9 y 10 (-22, -71, -72, -73) bien; foto [$foto] = trace agg; op 10 vació las agregaciones y dejó el anillo (rec=$re)"

# (f) Bordes del comando.
want "trace agg nada" "trace fail -22 argumento"
want "trace agg hist x" "trace fail -22 argumento"
want "trace agg clear x" "trace fail -22 argumento"
okif "(f) trace agg nada / hist x / clear x -> trace fail -22 argumento"

typewait "echo vivo" 30
clean | grep -qx "vivo" || bad "el shell no respondió al final"
clean | grep -q "user killed\|zone leak" && bad "un proceso murió por un fallo o hubo una fuga: $(clean | grep 'user killed\|zone leak' | head -2 | tr '\n' '|')"
okif "shell vivo, nadie muerto por un fallo, sin fugas"

if [ "$NFAIL" -gt 0 ]; then
    echo "FAIL: qemu_dtrace2_test: $NFAIL fallas"
    exit 1
fi
exit 0
