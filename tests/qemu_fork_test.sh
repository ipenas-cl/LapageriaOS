#!/usr/bin/env bash
# Etapa 4: fork con copia, exec desde anillo 3, wait y exit con código.
#
# `fork plant` escribe en el disco fork, fwait, fexec y fhijo (AXE2 de
# src/user/). Todo corre en anillo 3:
#
#   exec fork    fork (29): el hijo ve val = 33 heredado, lo cambia a 22; el
#                padre ve el pid del hijo, llena la tabla (SCHED: NPROC = 8) con 6
#                hijos zombis y el fork siguiente da FORK_E_NOSLOT
#                (-41), wait (31) bloqueante le da el pid en rax y el código 7
#                en rdx (`let (w, code) = syscall2(31, c, 0)`, PIN24), y su
#                val sigue en 33: la misma va (0x401000) es memoria distinta.
#   exec fwait   los bordes de wait, cada uno con su rdx: sin hijos (-60),
#                pid que no existe (-62), pid que no es hijo (-63), pid
#                inválido (-65), hijo vivo sin bloquear (-61), todos con
#                rdx=-1 (WAIT_NOCODE); luego el hijo con 7 en rdx. getpid por
#                syscall2 da rdx=0 (una syscall de un valor).
#   zone exec zf fwait  en una zona sin 3, 29 ni 31: cada wait da -1 (la
#                negación) con rdx=-1, getpid -1 con rdx=0.
#   exec fexec   exec (30): nada (-50), malo (-51), gordo (-52), puntero al
#                kernel (-55), y la imagen vieja sigue; luego exec de fhijo:
#                mismo pid, pila en cero, la imagen vieja liberada y nada de
#                fexec después del exec.
#   fork nomem   el pool del PMM vacío: fork da FORK_E_NOMEM (-40) y el padre
#                sigue.
#   zone exec    en una zona sin la syscall 29 en la máscara, fork da -1 (la
#                negación de la zona), que no es ninguno de los de arriba.
#   exec regs    PIN25: los registros que vuelven a anillo 3 tras las syscalls
#                28, 0 y wait(99) (sección 7).
#
# Después de cada corrida, `fork free` tiene que dar lo mismo que antes: las
# páginas copiadas, las de la imagen vieja y las tablas vuelven al PMM.
# Uso: tests/qemu_fork_test.sh [imagen]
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
pmm_free() {
    typewait "fork free" 50
    since "fork free" | sed -n 's/^fork pmm free=\([0-9][0-9]*\)$/\1/p' | tail -1
}

for _ in $(seq 150); do grep -q "lapageria> " "$SERIAL" 2>/dev/null && break; sleep 0.2; done
grep -q "lapageria> " "$SERIAL" || fail "no shell prompt"

typewait "fs format" 100
typewait "exec plant" 200
has "exec plant ok" || fail "exec plant: $(since 'exec plant')"
typewait "fork plant" 400
has "fork plant ok" || fail "fork plant: $(since 'fork plant')"
echo "ok   fork plant: fork, fwait, fexec y fhijo en el disco"

# El primer exec de la sesión toma, una sola vez, las dos tablas de la mitad
# compartida del kernel (shared_init: shared_pdpt y shared_pd, que se quedan).
# El pool de referencia se mide después.
typewait "exec hola" 300
free0=$(pmm_free)
[ -n "$free0" ] || fail "fork free no dio el pool"

# 1. fork con copia y wait.
typewait "exec fork" 600
out=$(since "exec fork")
printf '%s\n' "$out" | grep -q "user killed" && fail "exec fork: lo mataron: $out"
need "fork child before=33" "el hijo no heredó val=33"
need "fork child after=22" "el hijo no vio su escritura"
child=$(printf '%s\n' "$out" | sed -n 's/^fork parent child=\([0-9-][0-9]*\)$/\1/p')
[ -n "$child" ] || fail "el padre no imprimió el pid del hijo: $out"
[ "$child" -ge 9 ] || fail "pid del hijo $child (se esperaba >= 9: los pids 1..8 son de las ranuras que arma el shell, SCHED): $out"
need "fork child pid=$child" "el hijo no tiene el pid que vio el padre"
need "fork parent pid=1" "el padre no es el pid 1"
need "getpid $child" "getpid del hijo"
need "getpid 1" "getpid del padre"
need "fork again err=-41 n=6" "con la tabla llena (padre, hijo y 6 zombis: NPROC = 8) fork no dio FORK_E_NOSLOT"
need "fork reaped=6" "el padre no recogió a los 6 zombis"
need "fork wait=$child rdx=7" "wait no devolvió el pid en rax y el código 7 en rdx"
need "fork parent val=33" "la página del padre cambió con la escritura del hijo"
printf '%s\n' "$out" | grep -Eqx "exit pid=$child freed=[0-9]+" || fail "el hijo no salió: $out"
printf '%s\n' "$out" | grep -Eqx "exit pid=1 freed=[0-9]+" || fail "el padre no salió: $out"
need "exec ok" "exec fork no terminó"
free1=$(pmm_free)
[ "$free1" = "$free0" ] || fail "fork: el pool quedó en $free1, antes $free0 (fuga de páginas o tablas)"
echo "ok   fork: hijo pid=$child ve 0 y val=33, escribe 22; el padre ve su pid, val sigue en 33 (0x401000 distinta), con la tabla llena (8 ranuras: padre, hijo y 6 zombis) fork -41, 6 zombis recogidos, wait=$child y rdx=7 (syscall2), pool igual ($free0)"

# 2. Los bordes de wait.
typewait "exec fwait" 600
out=$(since "exec fwait")
printf '%s\n' "$out" | grep -q "user killed" && fail "exec fwait: lo mataron: $out"
# rdx en cada error es WAIT_NOCODE (-1), nunca un código válido (>= 0) ni el
# 7 de un wait anterior; una syscall de un valor deja 0 en rdx.
need "fwait getpid=1 rdx=0" "getpid por syscall2: rdx no es 0"
need "fwait nochild=-60 rdx=-1" "wait sin hijos"
need "fwait noent=-62 rdx=-1" "wait de un pid que no existe"
need "fwait notchild=-63 rdx=-1" "wait de un pid que no es hijo"
need "fwait arg=-65 rdx=-1" "wait de pid -5"
need "fwait alive=-61 rdx=-1" "wait sin bloquear con el hijo vivo"
wchild=$(printf '%s\n' "$out" | sed -n 's/^fwait child=\([0-9][0-9]*\)$/\1/p')
[ -n "$wchild" ] || fail "fwait no imprimió el hijo: $out"
need "fwait got=$wchild rdx=7" "wait(-1) bloqueante: pid en rax y código 7 en rdx"
need "fwait after=-60 rdx=-1" "wait después de recoger: rdx tiene que ser -1, no el 7 de antes"
need "exec ok" "exec fwait no terminó"
free2=$(pmm_free)
[ "$free2" = "$free0" ] || fail "fwait: el pool quedó en $free2, antes $free0"
echo "ok   wait: sin hijos -60, inexistente -62, no hijo -63, pid malo -65, vivo -61, todos con rdx=-1; wait(-1) da $wchild y rdx=7; después -60 con rdx=-1; getpid rdx=0"

# 3. exec desde anillo 3.
typewait "exec fexec" 600
out=$(since "exec fexec")
printf '%s\n' "$out" | grep -q "user killed" && fail "exec fexec: lo mataron: $out"
need "fexec start" "fexec no arrancó"
need "fexec pid=1" "pid de fexec"
need "fexec noent=-50" "exec de un archivo que no está"
need "fexec format=-51" "exec de un archivo con magic malo"
need "fexec toobig=-52" "exec de un archivo demasiado grande"
need "fexec fault=-55" "exec con el nombre en el kernel"
need "fexec alive" "la imagen vieja no siguió tras los exec fallidos"
printf '%s\n' "$out" | grep -Eqx "uexec pid=1 old=[0-9]+ freed=[0-9]+" || fail "no hay uexec: $out"
ul=$(printf '%s\n' "$out" | grep -E '^uexec pid=1 ')
old=$(printf '%s\n' "$ul" | sed 's/.* old=\([0-9]*\) .*/\1/')
fr=$(printf '%s\n' "$ul" | sed 's/.* freed=\([0-9]*\)$/\1/')
[ "$old" -gt 0 ] && [ "$old" = "$fr" ] || fail "exec: la imagen vieja tenía $old páginas y volvieron $fr: $out"
need "fhijo ok" "fhijo no corrió"
need "fhijo pid=1" "fhijo no tiene el pid de fexec"
need "fhijo val=44" "fhijo no tiene sus datos"
need "fhijo stack=0" "la pila de fhijo no estaba limpia"
printf '%s\n' "$out" | grep -q "^fexec after exec" && fail "salió código de fexec después del exec: $out"
need "exec ok" "exec fexec no terminó"
# Después del exec, nada de fexec.
printf '%s\n' "$out" | awk '/^uexec pid=1 /{u=1; next} u && /^fexec /{bad=1} END{exit bad}' || fail "línea de fexec después de uexec: $out"
free3=$(pmm_free)
[ "$free3" = "$free0" ] || fail "fexec: el pool quedó en $free3, antes $free0"
echo "ok   exec: nada -50, malo -51, gordo -52, puntero al kernel -55, la imagen sigue; exec fhijo: pid 1, datos 44, pila en 0, $fr páginas viejas liberadas, nada de fexec después"

# 4. fork sin memoria.
typewait "fork nomem" 900
out=$(since "fork nomem")
printf '%s\n' "$out" | grep -q "user killed" && fail "fork nomem: lo mataron: $out"
printf '%s\n' "$out" | grep -Eqx "fork nomem drained=[0-9]+ free=0" || fail "fork nomem no vació el pool: $out"
need "fork fail err=-40" "fork sin memoria no dio FORK_E_NOMEM"
need "fork parent alive" "el padre no siguió tras el fork fallido"
need "fork nomem ok" "los marcos no volvieron"
free4=$(pmm_free)
[ "$free4" = "$free0" ] || fail "fork nomem: el pool quedó en $free4, antes $free0"
typewait "echo vivo fork" 50
has "vivo fork" || fail "el shell no respondió"
echo "ok   fork sin memoria: FORK_E_NOMEM (-40), el padre sigue y sale, el pool vuelve ($free0)"

# 5. Una zona sin fork en la máscara: -1 es la negación, no un error de fork.
typewait "zone create zf 40" 200
typewait "zone exec zf fork" 600
out=$(since "zone exec zf fork")
need "fork fail err=-1" "fork en una zona sin la syscall 29"
need "fork parent alive" "el proceso de la zona no siguió"
echo "ok   zona sin la syscall 29: fork da -1 (negación de la zona), distinto de -40..-44"

# 5b. La misma zona niega la 31: wait da -1 con rdx=-1 (sin código), y una
# syscall de un valor negada (getpid, 3) da -1 con rdx=0.
typewait "zone exec zf fwait" 600
out=$(since "zone exec zf fwait")
printf '%s\n' "$out" | grep -q "user killed" && fail "zone exec zf fwait: lo mataron: $out"
need "fwait getpid=-1 rdx=0" "getpid negado por la zona"
need "fwait nochild=-1 rdx=-1" "wait negado por la zona (wait(-1))"
need "fwait noent=-1 rdx=-1" "wait negado por la zona (pid 99)"
need "fwait notchild=-1 rdx=-1" "wait negado por la zona (pid 1)"
need "fwait arg=-1 rdx=-1" "wait negado por la zona (pid -5)"
need "fwait forkfail=-1" "fork negado por la zona en fwait"
echo "ok   zona sin la syscall 31: wait da -1 con rdx=-1 (sin código), distinto de -60..-65; getpid negado -1 con rdx=0"

# 6. Con `zone fork` la zona puede hacer fork. Con cupo de sobra el hijo corre
# en la zona; con 9 páginas el padre (8) cabe y el hijo no: FORK_E_QUOTA.
typewait "zone create zz 40" 200
typewait "zone fork zz" 100
has "zone fork ok" || fail "zone fork zz: $(since 'zone fork zz')"
typewait "zone exec zz fork" 600
out=$(since "zone exec zz fork")
zchild=$(printf '%s\n' "$out" | sed -n 's/^fork parent child=\([0-9][0-9]*\)$/\1/p')
[ -n "$zchild" ] || fail "fork en la zona zz: $out"
need "fork wait=$zchild rdx=7" "wait en la zona zz"
need "fork parent val=33" "la copia en la zona zz"
need "zone exec ok" "zone exec zz fork no terminó sin fugas"
typewait "zone create zq 9" 200
typewait "zone fork zq" 100
typewait "zone exec zq fork" 600
out=$(since "zone exec zq fork")
need "fork fail err=-42" "fork con la cuota de la zona llena no dio FORK_E_QUOTA"
need "fork parent alive" "el padre de la zona zq no siguió"
need "zone exec ok" "zone exec zq fork dejó páginas tomadas"
typewait "zone ls" 100
tr -d '\r' < "$SERIAL" | grep -E '^zone [0-9]+ zq root=' | tail -1 | grep -q "pag=0 " || fail "la zona zq quedó con páginas: $(since 'zone ls')"
echo "ok   zone fork: en una zona con cupo el hijo $zchild corre y sale con 7; con 9 páginas FORK_E_QUOTA (-42), el padre sigue y la zona queda en pag=0"

# 7. PIN25 (Copihue v0.45.25): los registros que una syscall devuelve a anillo
# 3. `regs` (AXE1, src/user/regs.lap, lo escribe `fork plant`) pone un
# centinela distinto en rbx, rsi, rdx, r10, r8, r9 y rdi, hace la syscall y
# guarda los registros justo después. Tres caminos de sys_user:
#   t28  cpu_ticks (28)
#   t0   syscall 0, sin manejador: vuelve por el final de sys_user
#   w31  wait(99, 1) sin bloquear: rax = WAIT_E_NOENT (-62), rdx = WAIT_NOCODE (-1)
#   t32  zone_ctl (32, ZONAS-01) con op = el centinela de rdi: op desconocida,
#        rax = -22 y rdx = 0
# Salvo rax, y rdx en wait (sys_user devuelve dos valores), todos tienen que
# volver en 0. Con v0.45.24 volvían centinelas del usuario (el rdi que el
# prólogo pasa a rsi) y datos del kernel (en w31, rdi = 0x6ff20, una dirección
# de la pila de syscall, y rsi = -62).
typewait "exec regs" 600
out=$(since "exec regs")
printf '%s\n' "$out" | grep -q "user killed" && fail "exec regs: lo mataron: $out"
reg() { printf '%s\n' "$out" | awk -v t="$1" -v r="$2" '$1=="regs" && $2==t {for(i=3;i<=NF;i++){split($i,a,"="); if(a[1]==r) print a[2]}}' | tail -1; }
Z=0000000000000000
for t in t28 t0 t32; do
    printf '%s\n' "$out" | grep -q "^regs $t " || fail "regs $t no salió: $out"
    for r in rbx rsi rdx r10 r8 r9 rdi; do
        v=$(reg "$t" "$r")
        [ "$v" = "$Z" ] || fail "regs $t: $r volvió con $v a anillo 3, no 0 (fuga de registros tras la syscall)"
    done
done
printf '%s\n' "$out" | grep -q "^regs w31 " || fail "regs w31 no salió: $out"
[ "$(reg w31 rax)" = ffffffffffffffc2 ] || fail "regs w31: wait(99) no dio WAIT_E_NOENT (-62) en rax: $(reg w31 rax)"
[ "$(reg w31 rdx)" = ffffffffffffffff ] || fail "regs w31: rdx no es WAIT_NOCODE (-1): $(reg w31 rdx)"
for r in rbx rsi r10 r8 r9 rdi; do
    v=$(reg w31 "$r")
    [ "$v" = "$Z" ] || fail "regs w31: $r volvió con $v a anillo 3, no 0 (fuga de registros tras la syscall)"
done
need "exec ok" "exec regs no terminó"
printf "%s\n" "$out" | grep -q "^regs t32 " || fail "regs t32 no salió: $out"
[ "$(reg t32 rax)" = ffffffffffffffea ] || fail "regs t32: zone_ctl con op desconocida no dio -22 en rax: $(reg t32 rax)"
echo "ok   regs: tras las syscalls 28, 0, 32 y wait(99), rbx rsi r10 r8 r9 rdi (y rdx salvo en wait) vuelven en 0; wait da (-62, -1)"
