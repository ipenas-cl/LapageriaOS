#!/usr/bin/env bash
# RED-05: sockets heredados en fork() con conteo de referencias (docs/red.md,
# «Sockets heredados en fork (RED-05)»). Un arranque de QEMU con una e1000 y
# slirp; hostfwd lleva puertos TCP y UDP del host a la global (10.0.2.15) y a
# la zona zr (10.0.2.25). filter-dump guarda la captura para tcpdump. Los
# programas (src/user/rsrv, rudp, rciclo, rzona, rsalta) los escribe `net
# plant`.
#
#   (a) `udp test` y `tcp test` (con `tcp test ref ok`): las referencias sin
#       dispositivo. `net socks` en cero.
#   (b) rsrv: servidor TCP accept() + fork() en el 7300. 3 clientes uno tras
#       otro y 3 a la vez (conectados los tres antes de mandar nada, y contestados
#       en orden inverso: el último contesta mientras los otros dos hijos siguen
#       vivos con su conexión). El padre cierra cada conexión heredada (close=0,
#       después recv=-9) y sigue aceptando; cada hijo cierra el escuchador
#       heredado (close=0, después accept=-9) sin cortárselo al padre, contesta
#       y cierra. Al final relisten=0 y `net socks` sin fd ni referencias.
#   (c) rudp: un socket UDP en padre e hijo. El hijo recibe y contesta y cierra;
#       el padre sigue recibiendo por el mismo socket. Al revés: el padre cierra
#       primero y bind del puerto da -98 hasta que el hijo, que sigue recibiendo,
#       también cierra.
#   (d) rciclo: 24 ciclos de fork + close / salida / muerte por fallo / exec
#       con el UDP 7320 y el TCP 7321 abiertos; cada ciclo los vuelve a abrir con
#       el fd 0. Después los 4 + 4 fd del proceso abren. Tope: con el escuchador
#       en 6 referencias fork da -45 y deshace la referencia del UDP que ya había
#       sumado. `net socks` en cero, forkfail=1, bad=0.
#   (e) rzona en la zona zr (zone ip 10.0.2.25): accept() + fork() dentro de la
#       zona. El hijo hereda zona e IP (bind con la IP de la global -99; bind sin
#       IP sirve), contesta por la conexión heredada. El 7350 de la global no lo
#       contesta nadie. En la captura, todo segmento del 7350 sale de 10.0.2.25.
#   (f) rsalta: el hijo de un proceso de la global pasa a zr con la syscall 9
#       llevándose el socket UDP heredado: recv y send dan -99 y lo que llega a
#       10.0.2.15:7360 mientras tanto se descarta (net ip drop +3: recv, send y
#       la entrega); después el padre recibe lo nuevo y no lo descartado.
#
# Cada comprobación que falla deja una línea FAIL y la prueba sigue; termina en
# 1 si hubo alguna. Si el shell deja de contestar, termina ahí.
# Uso: tests/qemu_red05_test.sh [imagen]. Necesita qemu-system-x86_64, socat,
# tcpdump y bash con /dev/tcp. RED05_PCAP=ruta guarda la captura y
# RED05_SERIAL=ruta el serial.
set -u
IMAGE=${1:-build/lapageriaos.img}
DATA_SRC=$(dirname "$IMAGE")/data.img
if [ ! -f "$DATA_SRC" ]; then echo "FAIL: no data image $DATA_SRC"; exit 1; fi
SOCAT=$(command -v socat) || { echo "FAIL: falta socat"; exit 1; }
TCPDUMP=$(command -v tcpdump) || { echo "FAIL: falta tcpdump"; exit 1; }
TMP=$(mktemp -d); MON=$TMP/mon.sock; SERIAL=$TMP/serial.log
DATA=$TMP/data.img
BOOT=$TMP/boot.img
PCAP=$TMP/red05.pcap
cp "$IMAGE" "$BOOT"
QPID=""
NFAIL=0
SECTORS=$(( $(wc -c < "$DATA_SRC") / 512 ))
dd if=/dev/zero of="$DATA" bs=512 count="$SECTORS" status=none

stop_qemu() {
    if [ -n "${QPID:-}" ] && kill -0 "$QPID" 2>/dev/null; then
        echo quit | "$SOCAT" - UNIX-CONNECT:"$MON" >/dev/null 2>&1 || true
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
trap 'exec 5>&- 6>&- 7>&- 2>/dev/null; stop_qemu; if [ -n "${RED05_PCAP:-}" ] && [ -f "$PCAP" ]; then cp "$PCAP" "$RED05_PCAP"; fi; if [ -n "${RED05_SERIAL:-}" ] && [ -f "$SERIAL" ]; then tr -d "\r" < "$SERIAL" > "$RED05_SERIAL"; fi; rm -rf "$TMP"' EXIT

fail() {
    echo "FAIL: $*"
    echo "--- serial ---"
    tr -d '\r' < "$SERIAL" 2>/dev/null | tail -80 || true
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

# Puertos del host: TCP PT -> 10.0.2.15:7300 (rsrv), PZ -> 10.0.2.25:7350
# (rzona), PZG -> 10.0.2.15:7350; UDP PU1/PU2 -> 10.0.2.15:7310/7311 (rudp),
# PS -> 10.0.2.15:7360 y PSZ -> 10.0.2.25:7361 (rsalta).
start_qemu() {
    local try
    for try in 1 2 3 4 5 6; do
        PT=$((20000 + RANDOM % 20000))
        PZ=$((PT + 1)); PZG=$((PT + 2)); PU1=$((PT + 3)); PU2=$((PT + 4)); PS=$((PT + 5)); PSZ=$((PT + 6))
        : > "$SERIAL"
        rm -f "$MON" "$PCAP"
        qemu-system-x86_64 -cpu qemu64 -drive format=raw,file="$BOOT" \
            -drive file="$DATA",format=raw,if=ide,index=1 \
            -display none -no-reboot \
            -nic none -netdev "user,id=n0,hostfwd=tcp:127.0.0.1:$PT-10.0.2.15:7300,hostfwd=tcp:127.0.0.1:$PZ-10.0.2.25:7350,hostfwd=tcp:127.0.0.1:$PZG-10.0.2.15:7350,hostfwd=udp:127.0.0.1:$PU1-10.0.2.15:7310,hostfwd=udp:127.0.0.1:$PU2-10.0.2.15:7311,hostfwd=udp:127.0.0.1:$PS-10.0.2.15:7360,hostfwd=udp:127.0.0.1:$PSZ-10.0.2.25:7361" \
            -device e1000,netdev=n0 -object filter-dump,id=f0,netdev=n0,file="$PCAP" \
            -serial file:"$SERIAL" -monitor unix:"$MON",server,nowait &
        QPID=$!
        sleep 0.5
        if kill -0 "$QPID" 2>/dev/null; then
            local i
            for i in $(seq 150); do grep -q "lapageria> " "$SERIAL" 2>/dev/null && return 0; sleep 0.2; done
            fail "no shell prompt"
        fi
        wait "$QPID" 2>/dev/null || true
        QPID=""
    done
    fail "qemu did not start (hostfwd o disco)"
}

. "$(dirname "$0")/qemu_mon.sh"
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
has() { clean | grep -qx -- "$1"; }
count() { clean | grep -cx -- "$1" || true; }
countre() { clean | grep -c -- "$1" || true; }
# waitcount <línea> <n> <décimas>: 0 si la línea exacta aparece n veces a tiempo.
waitcount() {
    local i
    for i in $(seq "$3"); do
        if [ "$(count "$1")" -ge "$2" ]; then return 0; fi
        sleep 0.1
    done
    return 1
}
# waitre <regex> <n> <décimas>: lo mismo con una expresión (grep -c).
waitre() {
    local i
    for i in $(seq "$3"); do
        if [ "$(countre "$1")" -ge "$2" ]; then return 0; fi
        sleep 0.1
    done
    return 1
}
win() {
    clean | awk -v c="lapageria> $1" '
        $0 == c { buf = ""; cap = 1; next }
        cap && /^lapageria> / { cap = 0 }
        cap { buf = buf $0 "\n" }
        END { printf "%s", buf }'
}
want() {
    typewait "$1" "${3:-50}"
    win "$1" | grep -qx -- "$2" || bad "'$1' debía dar '$2': $(win "$1" | tr '\n' '|')"
}
# Corre `net socks` y deja su línea en SL.
SL=""
socks() { typewait "net socks" 30; SL=$(win "net socks" | grep "^net socks " | tail -1); }
# Campo <nombre>=<valor> de la línea $1 de net socks; tcp.<campo> para el TCP.
sfield() {
    local l=$1 f=$2 part
    case "$f" in
        tcp.*) part=${l#* tcp }; f=${f#tcp.} ;;
        *) part=${l#net socks udp }; part=${part%% tcp *} ;;
    esac
    printf '%s\n' "$part" | tr ' ' '\n' | sed -n "s/^$f=//p" | head -1
}
# Sin fugas: ningún socket con fd ni referencia, y las cuentas cierran. Deja la
# línea en SL.
socks_zero() {
    local f
    socks
    for f in used refs fds bad tcp.held tcp.refs tcp.fds tcp.bad; do
        [ "$(sfield "$SL" "$f")" = 0 ] || bad "$1: net socks $f=$(sfield "$SL" "$f") (esperaba 0): $SL"
    done
}
# ask <puerto> <datos>: un datagrama UDP; lo que vuelva en 2 s.
ask() { printf '%s' "$2" | "$SOCAT" -t2 - UDP:127.0.0.1:"$1",shut-none 2>/dev/null; }
# tcpask <puerto> <línea>: una conexión TCP, manda la línea y lee la respuesta.
tcpask() { printf '%s\n' "$2" | "$SOCAT" -t5 - TCP:127.0.0.1:"$1" 2>/dev/null; }
# drop=<n> de net stat, en ZD.
ZD=""
zdrop() { typewait "net stat" 30; ZD=$(win "net stat" | sed -n 's/^net ip drop=//p' | tail -1); }

start_qemu
out=$(echo "info network" | "$SOCAT" - UNIX-CONNECT:"$MON" 2>/dev/null || true)
printf '%s\n' "$out" | grep -q "user" || fail "qemu sin netdev user: $out"
typewait "fs format" 50
want "fork plant" "fork plant ok" 120
want "net plant" "net plant ok" 120

# ---- (a) sin dispositivo ----
want "udp test" "udp test ok" 80
typewait "tcp test" 150
has "tcp test ref ok" || bad "tcp test: falta 'tcp test ref ok': $(clean | grep '^tcp test' | tail -3 | tr '\n' '|')"
has "tcp test ok" || bad "tcp test: $(clean | grep '^tcp test' | tail -1)"
want "net up" "net up ok" 150
socks_zero "(a) inicio"
for f in dup unref forkfail; do
    [ "$(sfield "$SL" "tcp.$f")" = 0 ] || bad "(a) net socks $f no arranca en 0: $SL"
done
[ "$(sfield "$SL" tcp.max)" = 6 ] || bad "(a) net socks max: $SL"
okif "(a) udp test y tcp test con las referencias (fork_dup, close parcial, tope FORK_E_SOCK, release); net socks en cero, max=6"

# ---- (b) servidor TCP accept() + fork() ----
typeline "exec rsrv"
waitcount "rsrv listen=0" 1 100 || fail "rsrv no escuchó: $(clean | grep '^rsrv' | tail -3 | tr '\n' '|')"
for k in 1 2 3; do
    r=$(tcpask "$PT" "c$k")
    [ "$r" = "r05 k=$k c$k" ] || bad "(b) cliente $k (uno tras otro): recibió [$r]"
    waitre "^rsrv padre k=$k pid=[0-9]* close=0 recv=-9$" 1 50 || bad "(b) el padre no soltó la conexión $k"
done
# Tres a la vez: se conectan los tres y el padre los acepta (fork por cada uno)
# antes de que nadie mande nada; se contestan en orden inverso. Cada respuesta
# llega con los otros hijos todavía vivos, esperando su línea.
exec 5<>/dev/tcp/127.0.0.1/"$PT"
exec 6<>/dev/tcp/127.0.0.1/"$PT"
exec 7<>/dev/tcp/127.0.0.1/"$PT"
waitre "^rsrv padre k=[456] pid=[0-9]* close=0 recv=-9$" 3 100 || bad "(b) el padre no aceptó los 3 clientes a la vez: $(clean | grep '^rsrv padre' | tr '\n' '|')"
waitre "^rsrv hijo k=[456] close=0 accept=-9$" 3 100 || bad "(b) los 3 hijos no están vivos a la vez"
DONE='^rsrv hijo k=[456] n=3 tx=11 close=0$'
[ "$(countre "$DONE")" = 0 ] || bad "(b) un hijo terminó antes de que su cliente mandara algo"
printf 'c6\n' >&7; r6=""; read -r -t 5 -u 7 r6 || true
waitre "$DONE" 1 30 || true
[ "$(countre "$DONE")" = 1 ] || bad "(b) tras c6 debía haber terminado 1 hijo: $(countre "$DONE")"
printf 'c5\n' >&6; r5=""; read -r -t 5 -u 6 r5 || true
waitre "$DONE" 2 30 || true
[ "$(countre "$DONE")" = 2 ] || bad "(b) tras c5 debían haber terminado 2 hijos: $(countre "$DONE")"
printf 'c4\n' >&5; r4=""; read -r -t 5 -u 5 r4 || true
exec 5>&- 6>&- 7>&-
for p in "4:$r4" "5:$r5" "6:$r6"; do
    printf '%s\n' "${p#*:}" | grep -qx "r05 k=[456] c${p%%:*}" || bad "(b) cliente c${p%%:*} (a la vez): recibió [${p#*:}]"
done
[ "${r4% *}" != "${r5% *}" ] && [ "${r5% *}" != "${r6% *}" ] && [ "${r4% *}" != "${r6% *}" ] || bad "(b) dos clientes a la vez los atendió el mismo hijo: [$r4] [$r5] [$r6]"
waitre "^rsrv close=0 relisten=0 done=6$" 1 150 || bad "(b) rsrv no terminó con relisten=0 done=6: $(clean | grep '^rsrv close' | tr '\n' '|')"
waitcount "exec ok" 1 100 || fail "exec rsrv no volvió al shell"
for k in 1 2 3 4 5 6; do
    [ "$(countre "^rsrv hijo k=$k close=0 accept=-9$")" = 1 ] || bad "(b) hijo $k: el escuchador heredado no se cerró solo para él"
    [ "$(countre "^rsrv hijo k=$k n=3 tx=11 close=0$")" = 1 ] || bad "(b) hijo $k: no atendió (n=3 tx=11 close=0)"
    [ "$(countre "^rsrv reap pid=[0-9]* code=$k$")" = 1 ] || bad "(b) el hijo $k no se recogió con código $k"
done
socks_zero "(b) tras rsrv"
[ "$(sfield "$SL" tcp.dup)" = 12 ] || bad "(b) dup=12 (6 fork x 2 fd): $SL"
[ "$(sfield "$SL" tcp.unref)" = 12 ] || bad "(b) unref=12 (6 close del padre + 6 del hijo, sin cerrar): $SL"
okif "(b) rsrv accept()+fork(): 3 clientes seguidos y 3 a la vez (contestados en orden inverso con los otros hijos vivos); padre close=0 recv=-9, hijo close=0 accept=-9, cada hijo contesta y cierra, códigos 1..6; relisten=0; net socks sin fugas (dup=12 unref=12)"

# ---- (c) UDP heredado ----
B0=$(count "udp block 7310")
typeline "exec rudp"
waitcount "rudp bind=0" 1 100 || fail "rudp no abrió el 7310: $(clean | grep '^rudp' | tail -2 | tr '\n' '|')"
waitcount "udp block 7310" $((B0 + 1)) 100 || bad "(c) el hijo no esperó en el 7310"
r=$(ask "$PU1" "uno")
[ "$r" = "hijo:uno" ] || bad "(c) el hijo debía contestar hijo:uno: [$r]"
waitcount "udp block 7310" $((B0 + 2)) 100 || bad "(c) el padre no esperó en el 7310 tras el close del hijo"
r=$(ask "$PU1" "dos")
[ "$r" = "padre:dos" ] || bad "(c) el padre debía contestar padre:dos por el socket que el hijo cerró: [$r]"
waitcount "udp block 7311" 1 100 || bad "(c) el hijo2 no esperó en el 7311"
r=$(ask "$PU2" "cuatro")
[ "$r" = "hijo2:cuatro" ] || bad "(c) el hijo2 debía contestar hijo2:cuatro después del close del padre: [$r]"
waitcount "exec ok" 2 100 || fail "exec rudp no volvió al shell"
has "rudp hijo rx=uno tx=0 close=0" || bad "(c) rudp hijo: $(clean | grep '^rudp hijo ' | tr '\n' '|')"
clean | grep -qx "rudp padre wait=[0-9]* code=0" || bad "(c) rudp padre wait"
has "rudp padre rx=dos tx=0 close=0 rebind=0" || bad "(c) rudp padre: rx=dos y rebind=0 tras cerrar los dos: $(clean | grep '^rudp padre' | tr '\n' '|')"
has "rudp padre close2=0 bind2=-98" || bad "(c) con el padre cerrado y el hijo vivo el 7311 debía seguir ocupado (-98)"
has "rudp hijo2 rx=cuatro tx=0 close=0" || bad "(c) rudp hijo2: $(clean | grep '^rudp hijo2' | tr '\n' '|')"
clean | grep -qx "rudp padre wait2=[0-9]* code=0 rebind2=0" || bad "(c) rudp: tras cerrar los dos el 7311 debía quedar libre"
r=$(ask "$PU1" "tres")
[ -z "$r" ] || bad "(c) el 7310 contestó sin dueños: [$r]"
socks_zero "(c) tras rudp"
okif "(c) rudp: el hijo cierra y el padre sigue recibiendo y contestando; el padre cierra primero (bind -98) y el hijo sigue; libre (rebind=0) solo cuando cierran los dos"

# ---- (d) ciclos, slots y tope ----
typeline "exec rciclo"
waitcount "rciclo done" 1 600 || bad "(d) rciclo no terminó: $(clean | grep '^rciclo' | tail -3 | tr '\n' '|')"
waitcount "exec ok" 3 200 || fail "exec rciclo no volvió al shell"
has "rciclo ciclos=24 c10=6 c11=6 c270=6 c0=6" || bad "(d) ciclos: $(clean | grep '^rciclo ciclos\|^rciclo i=\|^rciclo fork' | tr '\n' '|')"
has "rciclo slots udp=4 tcp=4" || bad "(d) slots: $(clean | grep '^rciclo slots' | tr '\n' '|')"
has "rciclo forklim=-45 close=0 rollback=0" || bad "(d) tope: $(clean | grep '^rciclo forklim' | tr '\n' '|')"
has "rciclo lim hijos=5 c20=5 close=0 relisten=0" || bad "(d) tope, hijos: $(clean | grep '^rciclo lim' | tr '\n' '|')"
[ "$(countre '^fhijo ok')" -ge 6 ] || bad "(d) los 6 exec de fhijo con sockets abiertos: $(countre '^fhijo ok')"
socks_zero "(d) tras rciclo"
[ "$(sfield "$SL" tcp.forkfail)" = 1 ] || bad "(d) forkfail=1: $SL"
okif "(d) rciclo: 24 fork con UDP+TCP abiertos (close, salida, #PF, exec), cada ciclo reabre los puertos con fd 0; 4+4 fd; tope: fork -45 deshace la referencia ya sumada (rollback=0); net socks sin fugas, forkfail=1"

# ---- (e) accept() + fork() en una zona con IP exclusiva ----
typewait "zone create zr 64" 50
ZR=$(win "zone create zr 64" | sed -n 's/^zone created \([0-9]*\).*/\1/p' | head -1)
[ -n "$ZR" ] || fail "zone create zr: $(win 'zone create zr 64' | tr '\n' '|')"
want "zone net zr" "zone net ok"
want "zone fork zr" "zone fork ok"
want "zone ip zr 10.0.2.25" "zone ip zr 10.0.2.25 ok"
typeline "zone exec zr rzona"
waitcount "rzona listen=0 global=-99" 1 100 || fail "rzona no escuchó en la zona: $(clean | grep '^rzona' | tail -2 | tr '\n' '|')"
r=$(tcpask "$PZG" "g")
[ -z "$r" ] || bad "(e) el 7350 de la global (10.0.2.15) contestó: [$r]"
r=$(tcpask "$PZ" "z1")
[ "$r" = "zr k=1 z1" ] || bad "(e) cliente 1 de la zona: [$r]"
r=$(tcpask "$PZ" "z2")
[ "$r" = "zr k=2 z2" ] || bad "(e) cliente 2 de la zona: [$r]"
waitcount "zone exec ok" 1 150 || fail "zone exec zr rzona no terminó"
for k in 1 2; do
    has "rzona hijo k=$k global=-99 bind=0 close=0 n=3 tx=10 cclose=0" || bad "(e) hijo $k: $(clean | grep "^rzona hijo k=$k" | tr '\n' '|')"
    clean | grep -qx "rzona padre k=$k close=0 wait=[0-9]* code=$k" || bad "(e) padre $k: $(clean | grep "^rzona padre k=$k" | tr '\n' '|')"
done
has "rzona done=2 close=0" || bad "(e) rzona done"
socks_zero "(e) tras rzona"
okif "(e) rzona en zr (10.0.2.25): accept()+fork() en la zona, el hijo hereda zona e IP (global -99, bind 0), contesta por la conexión heredada; el 7350 de la global no contesta; sin fugas"

# ---- (f) un socket heredado no cruza de zona ----
zdrop; D0=$ZD
B1=$(count "udp block 7360")
typeline "exec rsalta"
waitcount "rsalta bind=0" 1 100 || fail "rsalta no abrió el 7360"
waitcount "udp block 7361" 1 100 || bad "(f) el hijo no esperó en su 7361"
r=$(ask "$PS" "fuga")
[ -z "$r" ] || bad "(f) alguien contestó lo de 10.0.2.15:7360 con el hijo en la zona: [$r]"
r=$(ask "$PSZ" "fin")
[ -z "$r" ] || bad "(f) el 7361 de la zona contestó: [$r]"
waitcount "udp block 7360" $((B1 + 1)) 100 || bad "(f) el padre no esperó en el 7360"
r=$(ask "$PS" "dos")
[ "$r" = "padre:dos" ] || bad "(f) el padre debía contestar padre:dos: [$r]"
waitcount "exec ok" 4 100 || fail "exec rsalta no volvió al shell"
has "rsalta hijo zona=$ZR recv=-99 send=-99 bind=1 rx=3 fin=1" || bad "(f) hijo: $(clean | grep '^rsalta hijo' | tr '\n' '|')"
clean | grep -qx "rsalta padre wait=[0-9]* code=0 rx=dos tx=0 resto=-11 close=0" || bad "(f) padre (rx=dos, sin 'fuga' en la cola): $(clean | grep '^rsalta padre' | tr '\n' '|')"
zdrop; D1=$ZD
[ "$((D1 - D0))" = 3 ] || bad "(f) net ip drop debía subir 3 (recv, send, entrega): $D0 -> $D1"
socks_zero "(f) tras rsalta"
okif "(f) rsalta: el hijo en zr con el socket de la global: recv -99, send -99, lo que llega se descarta (drop +3); el padre recibe después lo nuevo y no lo descartado; sin fugas"

# ---- (g) la captura ----
stop_qemu
PT_TXT=$TMP/pcap.txt
"$TCPDUMP" -nn -r "$PCAP" 'tcp src port 7350' 2>/dev/null > "$PT_TXT" || true
[ -s "$PT_TXT" ] || bad "(g) la captura no tiene segmentos del 7350"
# Lo único que sale del 7350 desde otra IP es el RST de la global (10.0.2.15
# no escucha ahí) al cliente que probó esa IP: nunca un SYN|ACK ni datos.
if grep -v ' IP 10\.0\.2\.25\.7350 > ' "$PT_TXT" | grep ' IP ' | grep -qv 'Flags \[R'; then
    bad "(g) un segmento del 7350 que no es RST salió de otra IP: $(grep -v ' IP 10\.0\.2\.25\.7350 > ' "$PT_TXT" | grep -v 'Flags \[R' | head -2 | tr '\n' '|')"
fi
grep -q ' IP 10\.0\.2\.15\.7350 > .*Flags \[R' "$PT_TXT" || bad "(g) el 7350 de la global no contestó con RST"
grep -q ' IP 10\.0\.2\.25\.7350 > .*length [1-9]' "$PT_TXT" || bad "(g) las respuestas de rzona no salieron de 10.0.2.25"
"$TCPDUMP" -nn -r "$PCAP" 'udp src port 7360' 2>/dev/null | grep -q ' IP 10\.0\.2\.15\.7360 > ' || bad "(g) la respuesta del 7360 no salió de 10.0.2.15"
if "$TCPDUMP" -nn -r "$PCAP" 'tcp src port 7300' 2>/dev/null | grep -v ' IP 10\.0\.2\.15\.7300 > ' | grep -q ' IP '; then
    bad "(g) un segmento del 7300 salió de otra IP"
fi
okif "(g) captura: las respuestas del 7350 (zr) salen de 10.0.2.25 y desde 10.0.2.15:7350 solo un RST; los del 7300 y el 7360 de 10.0.2.15"

if [ "$NFAIL" -ne 0 ]; then
    echo "FAIL: qemu_red05_test: $NFAIL comprobaciones fallaron"
    exit 1
fi
echo "ok   qemu_red05_test: sockets heredados en fork con conteo de referencias"
exit 0
