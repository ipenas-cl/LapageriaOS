#!/usr/bin/env bash
# SHELL-PREEMPT: el shell se puede interrumpir por el PIT en comandos normales
# (docs/zonas.md «Candados y shell apropiable»).
#
# Un QEMU propio con una e1000 y slirp. hostfwd lleva un puerto del host al 80
# de 10.0.2.16 (la zona wa, con httpd). El shell trabaja con `rep <n>
# <comando>[;<comando>...]`: comandos reales seguidos, sin esperar teclas.
#
#   (a) httpd en una zona en segundo plano contesta 200 (y su página) a tres
#       curl MIENTRAS el shell corre `rep` de fs bigr, fs ls, fs cat, zone
#       list, ps y disk rd (no spin): los tres curl vuelven después de `rep
#       begin` y antes de `rep fin`, las respuestas salen entre esas dos líneas,
#       y `rep fin` cuenta cambios de contexto del PIT con el shell dentro de
#       un comando (cambios > 0). Todos los `fs big r` del rep dicen ok.
#   (b) fs concurrente: dos zonas (fsw) escriben y releen 3 archivos 300 veces
#       mientras el shell escribe, lee y verifica los suyos con rep: las dos
#       dicen mal=0; sus archivos (f0..f2 de la última ronda y fin0..fin2)
#       y los del shell quedan byte a byte como deben; `fs scrub` limpio;
#       `lock` dice que hubo esperas del fs (parks fs > 0), que se soltaron
#       candados de procesos que salieron con ellos (muertos > 0) y bug=0,
#       viejos=0, todo libre.
#   (c) regs (la prueba de PIN25) en una zona en segundo plano que arranca con
#       el shell teniendo el candado de zonas (`lock run zone`): su wait espera
#       el candado (espera=1) y se vuelve a ejecutar; ninguna syscall le
#       devuelve a anillo 3 un registro del kernel (rbx rsi r10 r8 r9 rdi en 0,
#       rdx en 0 salvo wait), y r12/r13, donde regs guarda su estado, siguen
#       bien después de esperar (si no, regs se muere o escribe basura).
#   (d) cputot con el shell ocupado: gasta con cputot=300 queda cpu-stopped
#       con ticks=300/300 entre `rep begin` y `rep fin`.
#   (e) bordes con un candado tomado:
#       - cputot que se pasa mientras el shell tiene el candado de zonas
#         (`lock hold zone`): pendientes=1, el retiro sale después de `lock
#         hold fin` y con ticks=150/150 (no corrió de más);
#       - un fallo de anillo 3 (falla) con el candado tomado (`lock run zone`):
#         pendientes=1, `user killed ... vec=14` después de `lock run fin`,
#         la zona termina sin fuga;
#       - una zona detenida mientras su proceso espera el candado del fs
#         (`lock hold fs ... zone halt fw`): espera=1, halted pag=0, esperas
#         muertas > 0, el candado queda libre;
#       - errores del comando: candado que no existe, ticks fuera de rango,
#         run sin comando, palabra desconocida, rep anidado o vacío, comando
#         no permitido con zonas en segundo plano: cada uno su línea.
#   (f) cierre: zone bg fin sin fuga, `lock` todo libre, bug=0, viejos=0, sin
#       excepciones del kernel; el único proceso muerto por un fallo es falla.
#
# Cada comprobación que falla deja una línea FAIL y la prueba sigue; termina
# en 1 si hubo alguna. Si el shell deja de contestar, termina ahí.
# Uso: tests/qemu_shellpreempt_test.sh [imagen [soloa]]. Necesita
# qemu-system-x86_64, socat y curl. SP_SERIAL=ruta guarda el serial.
set -u
IMAGE=${1:-build/lapageriaos.img}
# `soloa` como segundo argumento: solo (a), con un rep de comandos que ya se
# permitían con zonas en segundo plano antes de SHELL-PREEMPT (fs ls/cat/stat,
# zone list, ps), para correrla contra una base a la que solo se le agregó
# `rep` (RESUMEN.md).
SOLOA=0
[ "${2:-}" = soloa ] && SOLOA=1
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
Z=0000000000000000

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
trap 'stop_qemu; if [ -n "${SP_SERIAL:-}" ]; then tr -d "\r" < "$SERIAL" > "$SP_SERIAL"; fi; rm -rf "$TMP"' EXIT

fail() {
    echo "FAIL: $*"
    echo "--- serial ---"
    tr -d '\r' < "$SERIAL" 2>/dev/null | tail -80 || true
    echo "FAIL: qemu_shellpreempt_test ($((NFAIL + 1)) comprobaciones)"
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

. "$(dirname "$0")/qemu_mon.sh"
typeline() {
    local s=$1 i c k
    [ "${#s}" -le 79 ] || fail "línea de más de 79 caracteres: $s"
    for ((i = 0; i < ${#s}; i++)); do
        c=${s:i:1}
        case "$c" in " ") k=spc ;; "-") k=minus ;; "/") k=slash ;; ".") k=dot ;; "=") k=equal ;; ",") k=comma ;; ";") k=semicolon ;; *) k=$c ;; esac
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
want() {
    local i
    typewait "$1" "${3:-50}"
    for i in $(seq 30); do
        win "$1" | grep -qx "$2" && return 0
        sleep 0.1
    done
    bad "'$1' debía dar '$2': $(win "$1" | tr '\n' '|')"
}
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
# Número de la primera línea después de la línea $2 que es $1 (regex), o 0.
lineafter() { clean | awk -v s="$2" -v re="^($1)\$" 'NR > s && $0 ~ re { print NR; exit }' | grep . || echo 0; }
# Líneas entre las líneas $1 y $2 (exclusivas).
between() { clean | awk -v a="$1" -v b="$2" 'NR > a && NR < b'; }
# Espera a que aparezca una línea `rep fin` más; deja su número en RF.
RF=0
waitrep() {
    local n0=$1 i
    for i in $(seq "${2:-1200}"); do
        [ "$(clean | grep -c '^rep fin ')" -gt "$n0" ] && break
        sleep 0.1
    done
    RF=$(lineno 'rep fin n=.*')
}
get() { : > "$2"; : > "$3"; "$CURL" -s -0 --max-time 8 -D "$2" -o "$3" "http://127.0.0.1:$1${4:-/}"; }
status_of() { head -1 "$1" | tr -d '\r'; }
# Valor del campo $2 (clave=valor) en la línea $1.
field() { echo "$1" | tr ' ' '\n' | sed -n "s/^$2=//p" | head -1; }
# Contenido esperado de fsw: f<k> de la ronda r (48 bytes) y fin<k> (40).
fpat() {
    local r=$1 k=$2 j s=""
    for ((j = 0; j < 48; j++)); do s+=$(printf "\\$(printf %03o $((97 + (r * 7 + k * 5 + j) % 26)))"); done
    echo "$s"
}
finpat() {
    local k=$1 j s=""
    for ((j = 0; j < 40; j++)); do s+=$(printf "\\$(printf %03o $((65 + (k * 3 + j) % 26)))"); done
    echo "$s"
}

start_qemu
for _ in $(seq 150); do grep -q "lapageria> " "$SERIAL" 2>/dev/null && break; sleep 0.2; done
grep -q "lapageria> " "$SERIAL" || fail "no shell prompt"

typewait "fs format" 50
want "tcp plant" "tcp plant ok" 80
want "fork plant" "fork plant ok" 600
typewait "fs mkdir /m" 30
typewait "fs mkdir /s" 30
want "fs bigw /s/big 64 7" "fs big w size=65536 crc=[0-9a-fx]*" 100
want "fs write /s/k texto-del-shell" "fs write ok" 30
want "net up" "net up ok" 150

# ---- (a) httpd contesta mientras el shell corre comandos reales ----
NET="syscalls=1,5,7,12,13,14,15,17,18,19,20,21,22,28"
mf /m/wa "name=wa" "program=httpd" "mem=32" "ip=10.0.2.16" "$NET"
want "zone create /m/wa" "zone created 1 wa defined"
typewait "fs write /zonas/wa/sitio zona-wa" 30
wantbg wa 1
waitcount "httpd listen 80" 1 100 || bad "wa: no hay 'httpd listen 80'"
settle
get "$PA" "$TMP/h0" "$TMP/b0" || bad "curl a wa con el shell esperando teclas no contestó"
settle
h0=$(count "httpd 200 GET /")
nrep=$(clean | grep -c '^rep fin ')
if [ "$SOLOA" = 1 ]; then
    typeline "rep 250 fs ls /s;fs cat /s/k;zone list;ps;fs stat /s/big"
else
    typeline "rep 250 fs bigr /s/big 7;fs ls /s;fs cat /s/k;zone list;ps;disk rd 900 32"
fi
waitcount "rep begin n=250" 1 50 || bad "rep no empezó: $(clean | tail -3 | tr '\n' '|')"
sleep 0.3
rcs=""
for c in 1 2 3; do
    get "$PA" "$TMP/ha$c" "$TMP/ba$c"; rc=$?
    rcs="$rcs $rc"
    [ "$rc" = 0 ] || bad "curl $c a wa durante rep no contestó (rc=$rc)"
    [ "$(status_of "$TMP/ha$c")" = "HTTP/1.0 200 OK" ] || bad "curl $c durante rep: '$(status_of "$TMP/ha$c")'"
    grep -q "<p>sitio: zona-wa</p>" "$TMP/ba$c" || bad "curl $c durante rep: la página no dice sitio: zona-wa"
done
fin_during=0
[ "$(clean | grep -c '^rep fin ')" -gt "$nrep" ] && fin_during=1
[ "$fin_during" = 0 ] || bad "rep ya había terminado cuando volvieron los curl: no prueba nada"
waitrep "$nrep" 2400
settle
rl=$(clean | grep '^rep fin ' | tail -1)
echo "$rl" | grep -qE '^rep fin n=250 ticks=[0-9]+ cambios=[1-9][0-9]* parks=[0-9]+$' || bad "rep fin: [$rl]"
rb=$(lineno 'rep begin n=250')
ng=$(between "$rb" "$RF" | grep -cx "httpd 200 GET /")
[ "$ng" -ge 3 ] || bad "las respuestas de httpd no salieron durante rep: $ng entre rep begin ($rb) y rep fin ($RF)"
if [ "$SOLOA" = 1 ]; then
    ncat=$(between "$rb" "$RF" | grep -cx "fs live texto-del-shell")
    [ "$ncat" = 250 ] || bad "fs cat /s/k durante rep: $ncat de 250"
    okif "(a, soloa) httpd contesta 200 a 3 curl (rc:$rcs) durante 'rep 250' de fs ls/cat/stat, zone list y ps: $ng respuestas entre rep begin y rep fin; $rl"
    stop_qemu
    if [ "$NFAIL" -gt 0 ]; then
        echo "FAIL: qemu_shellpreempt_test soloa ($NFAIL comprobaciones)"
        exit 1
    fi
    echo "PASS: qemu_shellpreempt_test soloa"
    exit 0
fi
nok=$(between "$rb" "$RF" | grep -cx "fs big r size=65536 crc=[0-9a-fx]* ok")
nbad=$(between "$rb" "$RF" | grep -c "^fs big r .* bad$")
[ "$nok" = 250 ] && [ "$nbad" = 0 ] || bad "fs bigr durante rep: ok=$nok bad=$nbad (esperaba 250 y 0)"
ncat=$(between "$rb" "$RF" | grep -cx "fs live texto-del-shell")
[ "$ncat" = 250 ] || bad "fs cat /s/k durante rep: $ncat de 250"
ndk=$(between "$rb" "$RF" | grep -cE "^disk rd lba=900 n=32 crc=0x[0-9a-f]{8}$")
[ "$ndk" = 250 ] || bad "disk rd durante rep: $ndk de 250"
ndc=$(between "$rb" "$RF" | grep -E "^disk rd lba=900 n=32 crc=" | sort -u | wc -l | tr -d ' ')
[ "$ndc" = 1 ] || bad "disk rd dio $ndc CRC distintos para los mismos sectores"
want "lock" "lock fs=libre zone=libre net=libre con=libre .* bug=0 desorden=0 pausas=[0-9]* diferidos=[0-9]* cmd=[1-9][0-9]* cede=[0-9]* espera=0"
okif "(a) httpd en una zona en segundo plano contesta 200 a 3 curl (rc:$rcs) durante 'rep 250' de fs bigr/ls/cat, zone list, ps y disk rd: $ng respuestas entre rep begin y rep fin; $rl"
want "zone halt wa" "zone halted wa pag=0"
settle

# ---- (b) fs concurrente entre zonas y shell ----
FSW="syscalls=1,5,6,7"
mf /m/fz "name=fz" "program=fsw" "mem=16" "$FSW"
want "zone create /m/fz" "zone created 2 fz defined"
mf /m/fy "name=fy" "program=fsw" "mem=16" "$FSW"
want "zone create /m/fy" "zone created 3 fy defined"
typewait "fs write /zonas/fz/modo n" 30
typewait "fs write /zonas/fy/modo n" 30
p0=$(win "lock" | sed -n 's/.* parks fs=\([0-9]*\) .*/\1/p')
nrep=$(clean | grep -c '^rep fin ')
wantbg fz 1
typeline "rep 150 fs write /s/k2 escrito-por-el-shell;fs cat /s/k2;fs bigr /s/big 7"
waitcount "zone boot bg fy pid=2" 0 1
typeline "zone boot fy bg"
waitrep "$nrep" 3000
waitcount "fsw fin rondas=300 mal=0" 2 1200 || bad "fsw: falta 'fsw fin rondas=300 mal=0' de las dos zonas: $(clean | grep '^fsw' | tr '\n' '|')"
clean | grep -q "^fsw fin rondas=300 mal=[1-9]" && bad "fsw: hubo rondas con bytes distintos: $(clean | grep '^fsw fin')"
waitcount "zone bg end fz estado=exited pag=0" 1 100 || bad "fz: falta zone bg end"
waitcount "zone bg end fy estado=exited pag=0" 1 100 || bad "fy: falta zone bg end"
settle
rl=$(clean | grep '^rep fin ' | tail -1)
echo "$rl" | grep -qE '^rep fin n=150 ticks=[0-9]+ cambios=[0-9]+ parks=[0-9]+$' || bad "rep fin (b): [$rl]"
rb=$(lineno 'rep begin n=150')
nok=$(between "$rb" "$RF" | grep -cx "fs big r size=65536 crc=[0-9a-fx]* ok")
[ "$nok" = 150 ] || bad "fs bigr durante (b): $nok de 150 ok"
ncat=$(between "$rb" "$RF" | grep -cx "fs live escrito-por-el-shell")
[ "$ncat" = 150 ] || bad "fs cat /s/k2 durante (b): $ncat de 150"
for zn in fz fy; do
    for k in 0 1 2; do
        want "fs cat /zonas/$zn/f$k" "fs live $(fpat 299 $k)"
        want "fs cat /zonas/$zn/fin$k" "fs live $(finpat $k)"
    done
done
want "fs cat /s/k" "fs live texto-del-shell"
want "fs cat /s/k2" "fs live escrito-por-el-shell"
want "fs bigr /s/big 7" "fs big r size=65536 crc=[0-9a-fx]* ok" 100
want "fs scrub" "fs scrub ok bloques=[0-9]*" 300
win "fs scrub" | grep -qE "^fs scrub (bad|leak|fail)" && bad "fs scrub: $(win 'fs scrub' | tr '\n' '|')"
typewait "lock" 30
ll=$(win "lock")
p1=$(echo "$ll" | sed -n 's/.* parks fs=\([0-9]*\) .*/\1/p')
md=$(echo "$ll" | sed -n 's/.* muertos=\([0-9]*\) .*/\1/p')
echo "$ll" | grep -qE '^lock fs=libre zone=libre net=libre con=libre .* viejos=0 bug=0 desorden=0 .* espera=0$' || bad "lock tras (b): $ll"
[ "${p1:-0}" -gt "${p0:-0}" ] || bad "(b) ninguna syscall esperó el candado del fs: parks fs $p0 -> $p1"
[ "${md:-0}" -gt 0 ] || bad "(b) ningún candado soltado por un proceso que salió con él: muertos=$md"
want "ticks" "ticks [0-9]*" 30
okif "(b) dos fsw (300 rondas de escribir y releer 3 archivos) y el shell (rep 150 de fs write/cat/bigr) a la vez: mal=0, archivos byte a byte, fs scrub ok; parks fs $p0 -> $p1, muertos=$md"
typewait "zone destroy wa" 30
typewait "zone destroy fz" 30
typewait "zone destroy fy" 30

# ---- (c) regs con el shell teniendo el candado de zonas ----
mf /m/rg "name=rg" "program=regs" "mem=16" "syscalls=1,5,28,31"
want "zone create /m/rg" "zone created 1 rg defined"
q0=$(win "lock" | sed -n 's/.* parks fs=[0-9]* zone=\([0-9]*\) .*/\1/p')
typewait "lock run zone 150 zone boot rg bg" 100
waitcount "lock run fin zone parks=[1-9][0-9]*" 1 100 || bad "regs: lock run no esperó: $(clean | grep '^lock run' | tail -2 | tr '\n' '|')"
lr=$(clean | grep '^lock run zone ticks=150 ' | tail -1)
echo "$lr" | grep -qE '^lock run zone ticks=150 espera=1 pendientes=0$' || bad "regs: el wait no esperó el candado de zonas: [$lr]"
waitcount "zone bg end rg estado=exited pag=0" 1 100 || bad "rg: falta zone bg end"
settle
out=$(clean | awk '/^lapageria> lock run zone 150 zone boot rg bg$/ {buf = ""; cap = 1} cap {buf = buf $0 "\n"} END {printf "%s", buf}')
printf '%s\n' "$out" | grep -q "user killed" && bad "regs en la zona: lo mataron: $(printf '%s\n' "$out" | grep 'user killed')"
reg() { printf '%s\n' "$out" | awk -v t="$1" -v r="$2" '$1=="regs" && $2==t {for(i=3;i<=NF;i++){split($i,a,"="); if(a[1]==r) print a[2]}}' | tail -1; }
for t in t28 t0 w31 t32; do
    printf '%s\n' "$out" | grep -q "^regs $t " || { bad "regs $t no salió: $(printf '%s\n' "$out" | grep '^regs' | tr '\n' '|')"; continue; }
    for r in rbx rsi r10 r8 r9 rdi; do
        v=$(reg "$t" "$r")
        [ "$v" = "$Z" ] || bad "regs $t: $r volvió con $v a anillo 3 (fuga de registros tras esperar el candado)"
    done
    if [ "$t" != w31 ]; then
        v=$(reg "$t" rdx)
        [ "$v" = "$Z" ] || bad "regs $t: rdx volvió con $v"
    fi
done
[ "$(reg w31 rax)" = ffffffffffffffc2 ] || bad "regs w31: wait(99) no dio -62 tras esperar el candado: $(reg w31 rax)"
[ "$(reg w31 rdx)" = ffffffffffffffff ] || bad "regs w31: rdx no es -1: $(reg w31 rdx)"
q1=$(win "lock" | sed -n 's/.* parks fs=[0-9]* zone=\([0-9]*\) .*/\1/p')
typewait "lock" 30
q1=$(win "lock" | sed -n 's/.* parks fs=[0-9]* zone=\([0-9]*\) .*/\1/p')
[ "${q1:-0}" -gt "${q0:-0}" ] || bad "regs: parks zone no creció: $q0 -> $q1"
okif "(c) regs en segundo plano con el candado de zonas del shell: [$lr]; t28 t0 w31 t32 con rbx rsi r10 r8 r9 rdi en 0, w31 (-62, -1); parks zone $q0 -> $q1"
typewait "zone destroy rg" 30

# ---- (d) cputot con el shell ocupado en comandos ----
mf /m/gt "name=gt" "program=gasta" "mem=16" "cputot=300"
want "zone create /m/gt" "zone created 1 gt defined"
wantbg gt 1
nrep=$(clean | grep -c '^rep fin ')
typeline "rep 400 fs ls /s;zone list;ps;fs cat /s/k"
waitrep "$nrep" 3000
settle
rb=$(lineno 'rep begin n=400')
lc=$(lineno 'zone cpu-stopped gt pid=1 ticks=300/300')
[ "$lc" -gt 0 ] || bad "no salió 'zone cpu-stopped gt pid=1 ticks=300/300': $(clean | grep cpu-stopped | tr '\n' '|')"
[ "$rb" -gt 0 ] && [ "$lc" -gt "$rb" ] && [ "$RF" -gt "$lc" ] || bad "cpu-stopped no salió durante rep: begin=$rb cpu-stopped=$lc fin=$RF"
has "zone bg end gt estado=cpu-stopped pag=0" || bad "falta 'zone bg end gt estado=cpu-stopped pag=0'"
typewait "zone list" 30
win "zone list" | grep -q "^zone list 1 gt estado=cpu-stopped mem=0/16 .* ticks=300/300 " || bad "zone list gt: $(win 'zone list' | grep ' gt ')"
okif "(d) cputot=300 detiene gt mientras el shell corre 'rep 400' de comandos: cpu-stopped en la línea $lc, entre rep begin ($rb) y rep fin ($RF)"
typewait "zone destroy gt" 30

# ---- (e) bordes con un candado tomado ----
# cputot mientras el shell tiene el candado de zonas.
mf /m/gc "name=gc" "program=gasta" "mem=16" "cputot=150"
want "zone create /m/gc" "zone created 1 gc defined"
wantbg gc 1
typewait "lock hold zone 600" 100
waitcount "lock hold fin zone parks=[0-9]*" 1 100 || bad "lock hold zone no terminó"
waitcount "zone cpu-stopped gc pid=1 ticks=150/150" 1 50 || bad "gc: no salió 'zone cpu-stopped gc pid=1 ticks=150/150': $(clean | grep 'cpu-stopped gc' | tr '\n' '|')"
settle
lh=$(clean | grep '^lock hold zone ticks=600 ' | tail -1)
echo "$lh" | grep -qx 'lock hold zone ticks=600 espera=0 pendientes=1' || bad "gc: el retiro no quedó pendiente con el candado tomado: [$lh]"
lf=$(lineno 'lock hold fin zone parks=[0-9]+')
lc=$(lineno 'zone cpu-stopped gc pid=1 ticks=150/150')
[ "$lc" -gt "$lf" ] && [ "$lf" -gt 0 ] || bad "gc: el retiro salió antes de soltar el candado: fin=$lf cpu-stopped=$lc"
has "zone bg end gc estado=cpu-stopped pag=0" || bad "gc: falta zone bg end cpu-stopped"
typewait "zone destroy gc" 30
okif "(e1) cputot con el candado de zonas tomado: [$lh], retiro después de soltarlo (línea $lc > $lf) con ticks=150/150"

# Un fallo de anillo 3 con el candado tomado.
mf /m/zk "name=zk" "program=falla" "mem=16" "syscalls=1,5,28"
want "zone create /m/zk" "zone created 1 zk defined"
typewait "lock run zone 300 zone boot zk bg" 100
waitcount "lock run fin zone parks=[0-9]*" 2 100 || bad "zk: lock run no terminó"
waitcount "zone bg end zk estado=exited pag=0" 1 100 || bad "zk: falta zone bg end"
settle
lr=$(clean | grep '^lock run zone ticks=300 ' | tail -1)
echo "$lr" | grep -qx 'lock run zone ticks=300 espera=0 pendientes=1' || bad "zk: el fallo no quedó pendiente con el candado tomado: [$lr]"
lf=$(lineno 'lock run fin zone parks=[0-9]+')
lk=$(lineno 'user killed pid=1 vec=14 err=0x00000006 addr=0x0000000000000010')
lv=$(lineno 'falla va')
[ "$lk" -gt "$lf" ] && [ "$lf" -gt "$lv" ] && [ "$lv" -gt 0 ] || bad "zk: falla va=$lv, lock run fin=$lf, user killed=$lk (el retiro debía salir después de soltar el candado)"
has "exit pid=1 freed=[0-9]*" || bad "zk: falta exit pid=1"
typewait "zone destroy zk" 30
okif "(e2) fallo de anillo 3 con el candado de zonas tomado: [$lr], 'user killed ... vec=14' en la línea $lk, después de soltarlo ($lf)"

# Una zona detenida mientras su proceso espera el candado del fs.
mf /m/fw "name=fw" "program=fsw" "mem=16" "$FSW"
want "zone create /m/fw" "zone created 1 fw defined"
typewait "fs write /zonas/fw/modo w" 30
typewait "lock" 30
w0=$(win "lock" | sed -n 's/.* esperas-muertas=\([0-9]*\) .*/\1/p')
wantbg fw 1
waitcount "fsw ronda=50 mal=0" 1 300 || bad "fw: falta 'fsw ronda=50 mal=0'"
typewait "lock hold fs 200 zone halt fw" 100
waitcount "lock hold fin fs parks=[1-9][0-9]*" 1 100 || bad "fw: lock hold fs no terminó con parks > 0: $(clean | grep '^lock hold fin fs' | tail -1)"
settle
lh=$(clean | grep '^lock hold fs ticks=200 ' | tail -1)
echo "$lh" | grep -qx 'lock hold fs ticks=200 espera=1 pendientes=0' || bad "fw: el proceso no esperaba el candado del fs: [$lh]"
has "zone halted fw pag=0" || bad "fw: falta 'zone halted fw pag=0'"
clean | grep -q "^fsw ronda=[0-9]* mal=[1-9]" && bad "fw: rondas con bytes distintos: $(clean | grep '^fsw ronda' | tail -1)"
typewait "lock" 30
ll=$(win "lock")
w1=$(echo "$ll" | sed -n 's/.* esperas-muertas=\([0-9]*\) .*/\1/p')
echo "$ll" | grep -qE '^lock fs=libre zone=libre net=libre con=libre .* viejos=0 bug=0 desorden=0 .* espera=0$' || bad "fw: lock: $ll"
[ "${w1:-0}" -gt "${w0:-0}" ] || bad "fw: esperas-muertas no creció: $w0 -> $w1"
typewait "ps" 30
win "ps" | grep -q '^ps [0-9]* pid=' && bad "fw: quedó un proceso en ps: $(win ps | tr '\n' '|')"
want "fs scrub" "fs scrub ok bloques=[0-9]*" 300
typewait "zone destroy fw" 30
okif "(e3) zone halt con el proceso esperando el candado del fs: [$lh], halted pag=0, esperas-muertas $w0 -> $w1, fs scrub ok"

# Errores del comando (con una zona en segundo plano, para `shell busy`).
mf /m/gb "name=gb" "program=gasta" "mem=16"
want "zone create /m/gb" "zone created 1 gb defined"
# FS-03: snapshot para el fs diff de abajo (fs snap no corre con bg).
want "fs snap pre" "fs snap ok"
wantbg gb 1
want "lock hold xx 5" "lock fail 1 candado-desconocido"
want "lock hold con 5" "lock fail 1 candado-desconocido"
want "lock hold fs 0" "lock fail 2 ticks"
want "lock hold fs 6001" "lock fail 2 ticks"
want "lock run fs 5" "lock fail 3 sin-comando"
want "lock foo" "usage: lock \[hold|run <fs|zone|net> <ticks> \[comando\]\]"
want "rep 0 ps" "usage: rep <1..10000> <comando>\[;<comando>...\]"
want "rep 2 rep 2 ps" "usage: rep <1..10000> <comando>\[;<comando>...\]"
want "rep 2 ps;;ps" "usage: rep <1..10000> <comando>\[;<comando>...\]"
want "rep 2 ps;fs format" "shell busy: zonas en segundo plano"
win "rep 2 ps;fs format" | grep -q "^ps " && bad "rep con un comando no permitido corrió otro igual"
want "fs format" "shell busy: zonas en segundo plano"
want "disk rd 0 0" "usage: disk rd <lba> <1..256>"
want "disk rd 5 1" "disk rd lba=5 n=1 crc=0x[0-9a-f]*"
# FS-03: fs diff y fs stat solo leen (LK_FS) y corren con bg; fs snap del no.
want "fs diff pre" "fs diff ok cambios=[0-9]*"
want "fs stat" "fs stat total=[0-9]* usados=[0-9]* libres=[0-9]* snaps=1"
want "fs snap del pre" "shell busy: zonas en segundo plano"
want "zone halt gb" "zone halted gb pag=0"
settle
typewait "zone destroy gb" 30
want "fs snap del pre" "fs snap del ok"
okif "(e4) errores: candado inexistente (1), ticks (2), run sin comando (3), usage, rep anidado o vacío, comando no permitido: líneas distintas; fs diff y fs stat con bg, fs snap del no"

# ---- (f) cierre ----
want "lock" "lock fs=libre zone=libre net=libre con=libre .* viejos=0 bug=0 desorden=0 .* espera=0"
fin=$(clean | grep '^zone bg fin mem=' | tail -1)
echo "$fin" | grep -qx "zone bg fin mem=\([0-9]*\) antes=\1" || bad "zone bg fin: [$fin]"
has "zone leak" && bad "zone leak"
nk=$(clean | grep -c "^user killed")
[ "$nk" = 1 ] || bad "procesos muertos por un fallo: $nk (solo falla debía): $(clean | grep '^user killed' | tr '\n' '|')"
clean | grep -qE "^(exception|pf-cross|#DF|kernel halted|pmm free fail)" && bad "excepción del kernel: $(clean | grep -E '^(exception|pf-cross|kernel halted|pmm free fail)' | head -1)"
okif "(f) cierre: $fin, sin zone leak; candados libres, bug=0, viejos=0; solo falla murió por un fallo"

stop_qemu
if [ "$NFAIL" -gt 0 ]; then
    echo "FAIL: qemu_shellpreempt_test ($NFAIL comprobaciones)"
    exit 1
fi
echo "PASS: qemu_shellpreempt_test"
