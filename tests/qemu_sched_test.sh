#!/usr/bin/env bash
# SCHED: planificador apropiativo con zonas en segundo plano, N ranuras de
# proceso y wait bloqueante (docs/zonas.md «Planificador apropiativo»,
# docs/exec.md «wait bloqueante»).
#
# Un QEMU propio con una e1000 y slirp. hostfwd lleva un puerto del host al 80
# de 10.0.2.16 (la zona wa, con httpd).
#
#   (a) httpd en una zona en segundo plano contesta 200 a curl MIENTRAS el
#       shell corre `spin 600` (el shell gasta 6 s de PIT sin esperar teclas):
#       el curl termina antes de `spin fin`, y spin dice que los procesos
#       pasaron de la CPU del shell a la de un proceso (cambios > 0).
#   (b) dos procesos CPU-bound (gasta, en dos zonas) avanzan los dos: `ps`
#       muestra los ticks de cada uno, y los dos crecen entre dos `ps` con un
#       `spin` en medio; el PIT cambió de proceso a proceso (switch timer > 0).
#   (c) `cputot` detiene la zona en segundo plano mientras el shell corre
#       `spin`: `zone cpu-stopped` sale entre `spin begin` y `spin fin`, y la
#       zona queda cpu-stopped con ticks=<tope>/<tope>.
#   (d) la tabla de procesos llena (ptab): fork da -41 (tabla llena) con 7
#       hijos (NPROC = 8); con procs=3 en el manifiesto, -43 (tope de la zona)
#       con 2; desde una zona la syscall 32 da -1 (negada) y desde la global
#       -66 (tabla llena); `zone boot <z> bg` da 66 tabla-llena y `zone boot
#       <z>` 67 zonas-en-segundo-plano; liberar una ranura (wait) y volver a
#       crear anda; al final wait da -60.
#   (e) wait bloqueante (wblk): con el hijo dormido en recv y nadie más listo,
#       el padre duerme y despierta con el pid y el código 42; los bordes -60,
#       -65 (pid 0 y -5), -62, -63 y -61 (WNOHANG), cada uno con rdx=-1. En
#       primer plano (exec) y en una zona en segundo plano, con el shell
#       atendiendo mientras el padre duerme (con cuatro gasta en las ranuras
#       0..3: wblk y su hijo, con su socket UDP, en las ranuras 4 y 5).
#   (f) cierre: zone bg fin sin zone leak, nadie muerto por un fallo.
#
# Cada comprobación que falla deja una línea FAIL y la prueba sigue; termina
# en 1 si hubo alguna. Si el shell deja de contestar, termina ahí.
# Uso: tests/qemu_sched_test.sh [imagen]. Necesita qemu-system-x86_64, socat y
# curl. SCHED_SERIAL=ruta guarda el serial.
set -u
IMAGE=${1:-build/lapageriaos.img}
DATA_SRC=$(dirname "$IMAGE")/data.img
if [ ! -f "$DATA_SRC" ]; then echo "FAIL: no data image $DATA_SRC"; exit 1; fi
command -v socat >/dev/null || { echo "FAIL: falta socat"; exit 1; }
CURL=$(command -v curl) || { echo "FAIL: falta curl"; exit 1; }
TMP=$(mktemp -d); MON=$TMP/mon.sock; SERIAL=$TMP/serial.log
DATA=$TMP/data.img
BOOT=$TMP/boot.img
cp "$IMAGE" "$BOOT"
QPID=""
PA=0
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
trap 'stop_qemu; if [ -n "${SCHED_SERIAL:-}" ]; then tr -d "\r" < "$SERIAL" > "$SCHED_SERIAL"; fi; rm -rf "$TMP"' EXIT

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

start_qemu() {
    local try
    for try in 1 2 3 4 5 6; do
        PA=$((20000 + RANDOM % 20000))
        : > "$SERIAL"
        rm -f "$MON"
        qemu-system-x86_64 -cpu qemu64 -drive format=raw,file="$BOOT" \
            -drive file="$DATA",format=raw,if=ide,index=1 \
            -display none -no-reboot \
            -nic none -netdev "user,id=n0,hostfwd=tcp:127.0.0.1:$PA-10.0.2.16:80" \
            -device e1000,netdev=n0 \
            -serial file:"$SERIAL" -monitor unix:"$MON",server,nowait &
        QPID=$!
        sleep 0.5
        if kill -0 "$QPID" 2>/dev/null; then return 0; fi
        wait "$QPID" 2>/dev/null || true
        QPID=""
    done
    fail "qemu did not start (hostfwd o disco)"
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
has() { clean | grep -qx "$1"; }
count() { clean | grep -cx "$1" || true; }
waitcount() {
    local i
    for i in $(seq "$3"); do
        if [ "$(count "$1")" -ge "$2" ]; then return 0; fi
        sleep 0.1
    done
    return 1
}
# Salida de la última corrida del comando $1 (hasta el prompt siguiente).
win() {
    clean | awk -v c="lapageria> $1" '
        $0 == c { buf = ""; cap = 1; next }
        cap && /^lapageria> / { cap = 0 }
        cap { buf = buf $0 "\n" }
        END { printf "%s", buf }'
}
# want <comando> <línea exacta> [décimas]. La salida de un proceso en segundo
# plano mientras se teclea hace que el shell vuelva a mostrar el prompt, que
# cuenta como prompt nuevo: se espera un poco a que llegue la línea.
want() {
    local i
    typewait "$1" "${3:-50}"
    for i in $(seq 30); do
        win "$1" | grep -qx "$2" && return 0
        sleep 0.1
    done
    bad "'$1' debía dar '$2': $(win "$1" | tr '\n' '|')"
}
# wantbg <zona> <pid>: `zone boot <zona> bg` y la línea `zone boot bg <zona>
# pid=<pid>` en el serial (la salida de una zona puede caer entre el comando y
# el prompt siguiente, así que no se mira solo la ventana del comando).
wantbg() {
    typewait "zone boot $1 bg" 50
    waitcount "zone boot bg $1 pid=$2" 1 50 || bad "'zone boot $1 bg' no dio 'zone boot bg $1 pid=$2': $(win "zone boot $1 bg" | tr '\n' '|')"
}
mf() {
    local f=$1 l
    shift
    typewait "fs rm $f" 30
    for l in "$@"; do
        typewait "fs append $f $l" 30
    done
}
settle() {
    local a b i
    for i in $(seq 20); do
        a=$(prompts); sleep 0.3; b=$(prompts)
        [ "$a" = "$b" ] && return 0
    done
}
# Número de la línea (en el serial limpio) donde aparece por última vez $1
# (regex extendida, línea entera), o 0.
lineno() { clean | grep -nxE "$1" | tail -1 | cut -d: -f1 | grep . || echo 0; }
# ticks del proceso de la zona z en la última salida de `ps`.
psticks() { win "ps" | sed -n "s/^ps [0-9]* pid=[0-9]* zona=$1 estado=[a-z]* ticks=\\([0-9]*\\)\$/\\1/p" | head -1; }
get() { : > "$2"; : > "$3"; "$CURL" -s -0 --max-time 5 -D "$2" -o "$3" "http://127.0.0.1:$1${4:-/}"; }
status_of() { head -1 "$1" | tr -d '\r'; }

start_qemu
for _ in $(seq 150); do grep -q "lapageria> " "$SERIAL" 2>/dev/null && break; sleep 0.2; done
grep -q "lapageria> " "$SERIAL" || fail "no shell prompt"

typewait "fs format" 50
want "tcp plant" "tcp plant ok" 80
want "fork plant" "fork plant ok" 400
typewait "fs mkdir /m" 30
want "net up" "net up ok" 150

NET="syscalls=1,5,7,12,13,14,15,17,18,19,20,21,22,28"
mf /m/wa "name=wa" "program=httpd" "mem=32" "ip=10.0.2.16" "$NET"
want "zone create /m/wa" "zone created 1 wa defined"
typewait "fs write /zonas/wa/sitio zona-wa" 30

# ---- (a) httpd contesta mientras el shell corre un comando largo ----
wantbg wa 1
waitcount "httpd listen 80" 1 100 || bad "wa: no hay 'httpd listen 80'"
settle
get "$PA" "$TMP/h0" "$TMP/b0" || bad "curl a wa con el shell esperando teclas no contestó"
settle
nfin=$(clean | grep -c "^spin fin ")
typeline "spin 600"
waitcount "spin begin ticks=600" 1 50 || bad "spin no empezó: $(clean | tail -3 | tr '\n' '|')"
sleep 0.3
get "$PA" "$TMP/ha" "$TMP/ba"; rc=$?
fin_during=0
clean | grep -q "^spin fin" && fin_during=1
[ "$rc" = 0 ] || bad "curl a wa durante spin no contestó (rc=$rc)"
[ "$(status_of "$TMP/ha")" = "HTTP/1.0 200 OK" ] || bad "curl durante spin: '$(status_of "$TMP/ha")'"
grep -q "<p>sitio: zona-wa</p>" "$TMP/ba" || bad "curl durante spin: la página no dice sitio: zona-wa"
[ "$fin_during" = 0 ] || bad "spin ya había terminado cuando curl volvió: no prueba nada"
for i in $(seq 900); do [ "$(clean | grep -c "^spin fin ")" -gt "$nfin" ] && break; sleep 0.1; done
settle
sl=$(clean | grep '^spin fin ' | tail -1)
echo "$sl" | grep -qE '^spin fin ticks=6[0-9][0-9] shell=[0-9]+ procs=[0-9]+ cambios=[1-9][0-9]*$' || bad "spin fin: [$sl]"
waitcount "httpd 200 GET /" 2 30 || bad "falta el segundo 'httpd 200 GET /'"
settle
okif "(a) httpd en una zona en segundo plano contesta 200 durante 'spin 600' (el shell ocupado 6 s): $sl"

want "zone halt wa" "zone halted wa pag=0"
settle

# ---- (b) dos procesos CPU-bound avanzan los dos ----
mf /m/g1 "name=g1" "program=gasta" "mem=16"
want "zone create /m/g1" "zone created 2 g1 defined"
mf /m/g2 "name=g2" "program=gasta" "mem=16"
want "zone create /m/g2" "zone created 3 g2 defined"
wantbg g1 1
wantbg g2 2
settle
typewait "ps" 30
a1=$(psticks 2); b1=$(psticks 3)
sw1=$(win "ps" | sed -n 's/^ps switch timer=\([0-9]*\) .*/\1/p')
typewait "spin 100" 50
typewait "ps" 30
a2=$(psticks 2); b2=$(psticks 3)
sw2=$(win "ps" | sed -n 's/^ps switch timer=\([0-9]*\) .*/\1/p')
win "ps" | grep -qE '^ps switch timer=[0-9]+ shell=[0-9]+ yield=[0-9]+ q=2 nproc=8$' || bad "ps switch: $(win ps | tr '\n' '|')"
[ -n "$a1" ] && [ -n "$b1" ] && [ -n "$a2" ] && [ -n "$b2" ] || bad "ps no muestra los dos gasta: $(win ps | tr '\n' '|')"
[ "${a1:-0}" -gt 0 ] && [ "${b1:-0}" -gt 0 ] || bad "algún gasta no corrió: g1=$a1 g2=$b1"
[ "${a2:-0}" -gt "${a1:-0}" ] || bad "g1 no avanzó durante spin: $a1 -> $a2"
[ "${b2:-0}" -gt "${b1:-0}" ] || bad "g2 no avanzó durante spin: $b1 -> $b2"
[ "${sw2:-0}" -gt "${sw1:-0}" ] && [ "${sw1:-0}" -gt 0 ] || bad "el PIT no cambió de proceso a proceso: switch timer $sw1 -> $sw2"
okif "(b) dos gasta (CPU-bound) en g1 y g2: ticks g1 $a1 -> $a2, g2 $b1 -> $b2; switch timer $sw1 -> $sw2"
want "zone halt g1" "zone halted g1 pag=0"
want "zone halt g2" "zone halted g2 pag=0"
settle

# ---- (c) cputot detiene la zona mientras el shell está ocupado ----
mf /m/gt "name=gt" "program=gasta" "mem=16" "cputot=400"
want "zone create /m/gt" "zone created 4 gt defined"
wantbg gt 1
nfin=$(clean | grep -c "^spin fin ")
typeline "spin 1200"
for i in $(seq 900); do [ "$(clean | grep -c "^spin fin ")" -gt "$nfin" ] && break; sleep 0.1; done
settle
lb=$(lineno 'spin begin ticks=1200')
lc=$(lineno 'zone cpu-stopped gt pid=1 ticks=400/400')
lf=$(lineno 'spin fin ticks=.*')
[ "$lc" -gt 0 ] || bad "no salió 'zone cpu-stopped gt pid=1 ticks=400/400': $(clean | grep cpu-stopped | tr '\n' '|')"
[ "$lb" -gt 0 ] && [ "$lc" -gt "$lb" ] && [ "$lf" -gt "$lc" ] || bad "cpu-stopped no salió durante spin: begin=$lb cpu-stopped=$lc fin=$lf"
has "zone bg end gt estado=cpu-stopped pag=0" || bad "falta 'zone bg end gt estado=cpu-stopped pag=0'"
settle
typewait "zone list" 30
win "zone list" | grep -q "^zone list 4 gt estado=cpu-stopped mem=0/16 .* ticks=400/400 " || bad "zone list gt: $(win 'zone list' | grep ' gt ')"
okif "(c) cputot=400 detiene gt (en segundo plano) mientras el shell corre spin 1200: cpu-stopped en la línea $lc, entre spin begin ($lb) y spin fin ($lf)"

typewait "zone destroy g1" 30
typewait "zone destroy g2" 30
typewait "zone destroy gt" 30

# ---- (d) la tabla de procesos llena ----
PT="syscalls=1,4,5,16,29,31"
mf /m/pt "name=pt" "program=ptab" "mem=128" "procs=8" "$PT"
want "zone create /m/pt" "zone created 2 pt defined"
mf /m/zq "name=zq" "program=gasta" "mem=16"
want "zone create /m/zq" "zone created 3 zq defined"
mf /m/p3 "name=p3" "program=ptab" "mem=64" "procs=3" "$PT"
want "zone create /m/p3" "zone created 4 p3 defined"
mf /m/p9 "name=p9" "program=ptab" "procs=9"
want "zone create /m/p9" "zone fail 43 limite-enorme"
mf /m/p0 "name=p0" "program=ptab" "procs=0"
want "zone create /m/p0" "zone fail 42 limite-cero"
wantbg pt 1
waitcount "ptab full n=7 err=-41" 1 100 || bad "pt: falta 'ptab full n=7 err=-41': $(clean | grep '^ptab' | tr '\n' '|')"
waitcount "ptab ctl=-1" 1 30 || bad "pt: la syscall 32 desde una zona no dio -1"
waitcount "ptab hold" 1 30 || bad "pt: falta ptab hold"
settle
want "zone boot zq bg" "zone fail 66 tabla-llena"
want "zone boot zq" "zone fail 67 zonas-en-segundo-plano"
typewait "ps" 30
np=$(win "ps" | grep -c '^ps [0-9]* pid=')
[ "$np" = 8 ] || bad "ps con la tabla llena: $np procesos, esperaba 8"
waitcount "ptab wait=[1-9][0-9]* rdx=50" 1 100 || bad "pt: falta 'ptab wait=<pid> rdx=50': $(clean | grep '^ptab' | tr '\n' '|')"
waitcount "ptab again=[1-9][0-9]*" 1 50 || bad "pt: falta 'ptab again=<pid>' (fork tras liberar una ranura)"
waitcount "ptab fin n=7 err=-60" 1 50 || bad "pt: falta 'ptab fin n=7 err=-60'"
waitcount "zone bg end pt estado=exited pag=0" 1 50 || bad "pt: falta zone bg end"
settle
wantbg p3 1
waitcount "ptab full n=2 err=-43" 1 100 || bad "p3: falta 'ptab full n=2 err=-43' (tope de procesos de la zona)"
waitcount "ptab fin n=2 err=-60" 1 100 || bad "p3: falta 'ptab fin n=2 err=-60'"
settle
typewait "exec ptab" 300
w=$(win "exec ptab")
echo "$w" | grep -qx "ptab full n=7 err=-41" || bad "exec ptab (global): $(echo "$w" | grep '^ptab' | tr '\n' '|')"
echo "$w" | grep -qx "ptab ctl=-66" || bad "exec ptab: la syscall 32 con la tabla llena no dio -66: $(echo "$w" | grep ctl)"
echo "$w" | grep -qx "ptab fin n=7 err=-60" || bad "exec ptab: no recogió a los 7"
okif "(d) tabla llena: fork -41 con 7 hijos (NPROC=8), -43 con procs=3; syscall 32: -1 en una zona, -66 en la global; zone boot bg 66, zone boot 67; procs=9 43 y procs=0 42; wait libera una ranura y fork vuelve a andar"

# ---- (e) wait bloqueante ----
typewait "exec wblk" 300
w=$(win "exec wblk")
for l in "wblk nochild=-60 rdx=-1" "wblk zero=-65 rdx=-1" "wblk neg=-65 rdx=-1" "wblk noent=-62 rdx=-1" \
         "wblk notchild=-63 rdx=-1" "wblk nohang=-61 rdx=-1" "wblk after=-60 rdx=-1"; do
    echo "$w" | grep -qx "$l" || bad "exec wblk: falta '$l': $(echo "$w" | grep '^wblk' | tr '\n' '|')"
done
got=$(echo "$w" | sed -n 's/^wblk got=\([0-9]*\) rdx=42 child=\1$/\1/p')
[ -n "$got" ] || bad "exec wblk: el wait bloqueante no dio el pid del hijo y 42: $(echo "$w" | grep 'got=')"
okif "(e) exec wblk: con el hijo dormido en recv y nadie más listo, wait(-1) duerme y despierta con pid=$got y rdx=42; bordes -60, -65 (0 y -5), -62, -63, -61, cada uno con rdx=-1"

# En segundo plano, con cuatro gasta en las ranuras 0..3: wblk cae en la 4 y su
# hijo en la 5, así los sockets de una ranura >= 4 también se prueban (las
# tablas de UDP y TCP tenían 4 dueños fijos).
typewait "zone destroy pt" 30
typewait "zone destroy zq" 30
typewait "zone destroy p3" 30
for h in h1 h2 h3 h4; do
    mf /m/$h "name=$h" "program=gasta" "mem=16"
    typewait "zone create /m/$h" 30
done
mf /m/wb "name=wb" "program=wblk" "mem=32" "ip=10.0.2.17" "syscalls=1,3,4,5,12,14,25,29,31"
want "zone create /m/wb" "zone created 6 wb defined"
wantbg h1 1
wantbg h2 2
wantbg h3 3
wantbg h4 4
settle
wantbg wb 5
waitcount "wblk nohang=-61 rdx=-1" 2 100 || bad "wb: falta nohang"
want "ticks" "ticks [0-9]*" 30
waitcount "wblk after=-60 rdx=-1" 2 300 || bad "wb: falta after"
ln=$(lineno 'wblk nohang=-61 rdx=-1')
lt=$(lineno 'ticks [0-9]+')
lg=$(lineno 'wblk got=[0-9]+ rdx=42 child=[0-9]+')
[ "$lg" -gt 0 ] || bad "wb: el wait bloqueante en segundo plano no despertó con 42"
[ "$ln" -gt 0 ] && [ "$lt" -gt "$ln" ] && [ "$lg" -gt "$lt" ] || bad "wb: el shell no contestó 'ticks' mientras el padre dormía en wait: nohang=$ln ticks=$lt got=$lg"
has "wblk bind=-22" && bad "wb: el socket UDP de la ranura 5 dio -22"
okif "(e) wblk en una zona en segundo plano (ranuras 4 y 5, con cuatro gasta corriendo): el padre duerme en wait y el shell contesta 'ticks' (línea $lt, entre $ln y $lg); despierta con 42"
for h in h1 h2 h3 h4; do typewait "zone halt $h" 30; done
settle

# ---- (f) cierre ----
fin=$(clean | grep '^zone bg fin mem=' | tail -1)
echo "$fin" | grep -qx "zone bg fin mem=\([0-9]*\) antes=\1" || bad "zone bg fin: [$fin]"
has "zone leak" && bad "zone leak"
clean | grep -q "^user killed" && bad "un proceso murió por un fallo: $(clean | grep '^user killed' | head -1)"
clean | grep -qE "^(exception|pf-cross|#DF)" && bad "excepción del kernel: $(clean | grep -E '^(exception|pf-cross)' | head -1)"
okif "(f) cierre: $fin, sin zone leak ni procesos muertos por un fallo"

stop_qemu
if [ "$NFAIL" -gt 0 ]; then
    echo "FAIL: qemu_sched_test ($NFAIL comprobaciones)"
    exit 1
fi
echo "PASS: qemu_sched_test"
