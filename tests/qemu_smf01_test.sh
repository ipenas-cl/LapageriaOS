#!/usr/bin/env bash
# SMF-01: supervisión y reinicio automático de zonas, al estilo de Solaris SMF
# (docs/zonas.md «Supervisión y reinicio»). Dos arranques de QEMU sobre el
# MISMO disco de datos. Sin programas nuevos: falla (muere por un #PF de anillo
# 3, last_exit 270), hola y zpget (exit 0) y gasta (no termina), todos
# de src/user/ y escritos por `fork plant`, `exec plant` y `zone pget`.
#
#   Arranque 1.
#   (0) Bordes: `zone policy|clear|stat` sobre una zona inexistente 30, la
#       global 50; política inválida 86; max inválido (65, x, -1, de más) 87;
#       `zone clear` de una zona que no está en maintenance 89. Valores por
#       defecto: never, 3, last_exit=-.
#   (1) f (falla) con on-failure 2: `zone boot f` corre 3 veces (2 reinicios
#       automáticos en primer plano) y queda en maintenance: restarts=2/2,
#       last_exit=270 en zone stat, zone ls y zone list; zone-state en el
#       trazador: 0>1 1>2 2>3 3>2 2>3 3>2 2>6.
#   (2) `zone boot f` en maintenance: 88. `zone clear f` la deja defined con
#       restarts=0; otro `zone clear f`: 89; `zone clear nada`: 30. Y el
#       reinicio en segundo plano sin tocar el teclado: b (falla) con
#       on-failure 1 y `zone boot b bg` se reinicia una vez sola y pasa a
#       maintenance, sin fuga de memoria.
#   (3) p (zpget) y h (hola), los dos con exit 0 y on-failure: no se reinician
#       (exited, restarts=0, last_exit=0).
#   (4) g (gasta) con always 5 en segundo plano: `zone halt g` la deja halted y
#       no se reinicia (halt=1, last_exit=301, ni un zone-state 4>2).
#   (5) `zone save` de p y f escribe restart=on-failure y max_restarts=2;
#       manifiestos a mano: sin las claves (formato de antes) carga con never
#       y 3; restart=sometimes 86, max_restarts=99 87, fuera de orden 73.
#   Arranque 2. p y f vuelven con on-failure y max 2 (zone policy, zone show);
#       el viejo con never 3; `zone boot f` vuelve a dar 2 reinicios y
#       maintenance: la política recargada se aplica.
#
# La imagen de arranque se copia al directorio temporal; el disco de datos es nuevo.
# Uso: tests/qemu_smf01_test.sh [imagen]
# Necesita: qemu-system-x86_64, socat, gzip, od.
set -u
IMAGE=${1:-build/lapageriaos.img}
SOCAT=$(command -v socat) || { echo "FAIL: falta socat"; exit 1; }
command -v gzip >/dev/null || { echo "FAIL: falta gzip"; exit 1; }
[ -f "$IMAGE" ] || { echo "FAIL: no existe la imagen $IMAGE"; exit 1; }
TMP=$(mktemp -d); MON=$TMP/mon.sock; SERIAL=$TMP/serial.log
DATA=$TMP/data.img
BOOT=$TMP/boot.img
cp "$IMAGE" "$BOOT"
QPID=""
dd if=/dev/zero of="$DATA" bs=512 count=2048 status=none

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

start_qemu() {
    : > "$SERIAL"
    rm -f "$MON"
    qemu-system-x86_64 -cpu qemu64 -drive format=raw,file="$BOOT" \
        -drive file="$DATA",format=raw,if=ide,index=1 \
        -display none -no-reboot \
        -serial file:"$SERIAL" -monitor unix:"$MON",server,nowait &
    QPID=$!
    sleep 0.5
    kill -0 "$QPID" 2>/dev/null || fail "qemu did not start"
    local i
    for i in $(seq 150); do grep -q "lapageria> " "$SERIAL" 2>/dev/null && break; sleep 0.2; done
    grep -q "lapageria> " "$SERIAL" || fail "no shell prompt"
}

mon() { echo "$1" | socat - UNIX-CONNECT:"$MON" >/dev/null; }
typeline() {
    local s=$1 i c k
    for ((i = 0; i < ${#s}; i++)); do
        c=${s:i:1}
        case "$c" in " ") k=spc ;; "-") k=minus ;; "_") k=shift-minus ;; "/") k=slash ;; ".") k=dot ;; "=") k=equal ;; ",") k=comma ;; *) k=$c ;; esac
        mon "sendkey $k"
    done
    mon "sendkey ret"
    sleep 0.2
}
prompts() { grep -c "lapageria> " "$SERIAL" 2>/dev/null || true; }
# 0 si el serial termina en el prompt (el shell espera una tecla).
idle() { [ "$(tail -c 11 "$SERIAL" 2>/dev/null)" = "lapageria> " ]; }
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
# Salida de la última corrida del comando $1 (hasta el prompt siguiente).
win() {
    clean | awk -v c="lapageria> $1" '
        $0 == c { buf = ""; cap = 1; next }
        cap && /^lapageria> / { cap = 0 }
        cap { buf = buf $0 "\n" }
        END { printf "%s", buf }'
}
# want <comando> <línea exacta>: corre el comando y exige la línea en su salida.
want() {
    typewait "$1" "${3:-50}"
    # El prompt nuevo puede verse en el archivo serial antes de que la salida
    # del comando termine de volcarse (o antes de que salga el prompt que la
    # cierra). Se relee la ventana hasta 5 s, hasta que aparece la línea exacta
    # y la ventana ya está cerrada por el prompt siguiente; si no, falla igual.
    local i
    for i in $(seq 50); do
        if win "$1" | grep -qx -- "$2" && winclosed "$1"; then return 0; fi
        sleep 0.1
    done
    win "$1" | grep -qx -- "$2" || fail "'$1' debía dar '$2': $(win "$1" | tr '\n' '|')"
}
# 0 si la última corrida del comando $1 ya terminó con el prompt siguiente.
winclosed() {
    clean | awk -v c="lapageria> $1" '
        $0 == c { cap = 1; closed = 0; next }
        cap && /^lapageria> / { cap = 0; closed = 1 }
        END { exit closed ? 0 : 1 }'
}
inwin() { win "$1" | grep -qx -- "$2" || fail "'$1' sin '$2': $(win "$1" | tr '\n' '|')"; }
# mf <archivo> <línea>...: escribe un archivo nuevo, una línea por `fs append`.
mf() {
    local f=$1 l
    shift
    typewait "fs rm $f" 30
    for l in "$@"; do
        typewait "fs append $f $l" 30
        win "fs append $f $l" | grep -qx 'fs append ok' || fail "fs append $f $l: $(win "fs append $f $l" | tr '\n' '|')"
    done
}
# CRC-32 (el de blk.lap: el de gzip) de las líneas $@ con su '\n'.
crc() { printf '%s\n' "$@" | gzip -c | tail -c 8 | head -c 4 | od -An -tx4 | tr -d ' \n'; }
# smf <archivo> <línea>...: manifiesto guardado escrito a mano con su línea crc.
smf() {
    local f=$1
    shift
    mf "$f" "$@" "crc=$(crc "$@")"
}
waitline() {
    local i
    for i in $(seq "$2"); do has "$1" && return 0; sleep 0.1; done
    fail "no salió '$1'"
}
# Línea de la zona $1 en `zone ls` y en `zone list`.
zls() { typewait "zone ls" 30; win "zone ls" | grep "^zone [0-9]* $1 root="; }
zl() { typewait "zone list" 30; win "zone list" | grep "^zone list [0-9]* $1 "; }
# Transiciones zone-state (viejo>nuevo) de la zona $1 en `trace dump`.
zstates() {
    typewait "trace dump" 200
    win "trace dump" | awk -v Z="$1" '$3 == "zone-state" && $11 == Z { printf "%s>%s ", $7, $9 }'
}
GOOD_BODY() { printf '%s\n' "lzm=1" "name=$1" "program=zpget" "mem=16" "procs=2" "cpu=-" "cputot=-" "syscalls=1,5,6,7,8" "ip=-" "autoboot=0"; }

# ================= Arranque 1 =================
start_qemu
typewait "fs format" 50
want "fork plant" "fork plant ok" 600
want "exec plant" "exec plant ok" 100
want "zone pget" "zone pget plant ok" 100
want "trace on zone-state" "trace on zone-state"
want "trace clear" "trace clear"
typewait "fs mkdir /m" 30
mf /m/f "name=f" "program=falla" "syscalls=1,5,28"
want "zone create /m/f" "zone created 1 f defined"
ZF=1

# (0) bordes
want "zone policy nada on-failure" "zone fail 30 zona-inexistente"
want "zone policy global always" "zone fail 50 zona-sin-manifiesto"
want "zone policy f sometimes" "zone fail 86 politica-invalida"
want "zone policy f on" "zone fail 86 politica-invalida"
want "zone policy f on-failure 65" "zone fail 87 max-restarts-invalido"
want "zone policy f on-failure x" "zone fail 87 max-restarts-invalido"
want "zone policy f on-failure -1" "zone fail 87 max-restarts-invalido"
want "zone policy f on-failure 2 3" "zone fail 87 max-restarts-invalido"
want "zone policy f" "zone policy f restart=never restarts=0/3"
want "zone stat f" "zone stat f estado=defined restart=never restarts=0/3 last_exit=- halt=0 pend=0 proc=0"
want "zone stat nada" "zone fail 30 zona-inexistente"
want "zone stat global" "zone fail 50 zona-sin-manifiesto"
want "zone clear nada" "zone fail 30 zona-inexistente"
want "zone clear global" "zone fail 50 zona-sin-manifiesto"
want "zone clear f" "zone fail 89 zona-no-en-mantenimiento"
zls f | grep -q " tot=0 restart=never restarts=0/3$" || fail "zone ls f sin restart=never restarts=0/3: $(zls f)"
zl f | grep -q " ip=-$" || fail "zone list f (never, sin reinicios) tenía que quedar como antes: $(zl f)"
want "zone policy f on-failure 2" "zone policy f on-failure max=2 ok"
want "zone policy f" "zone policy f restart=on-failure restarts=0/2"
echo "ok   (0) zone policy/stat/clear: inexistente 30, global 50, política inválida 86, max inválido (65, x, -1, de más) 87, clear sin maintenance 89; por defecto never 0/3 last_exit=-"

# (1) on-failure 2 con falla: 2 reinicios y maintenance
typewait "zone boot f" 900
W=$(win "zone boot f")
[ "$(printf '%s\n' "$W" | grep -cx 'falla va')" = 3 ] || fail "zone boot f: falla tenía que correr 3 veces: $(printf '%s' "$W" | tr '\n' '|')"
[ "$(printf '%s\n' "$W" | grep -c '^user killed pid=')" = 3 ] || fail "zone boot f: 3 muertes por fallo: $(printf '%s' "$W" | tr '\n' '|')"
printf '%s\n' "$W" | grep -qx "zone restart f 1/2 last_exit=270" || fail "zone boot f sin 'zone restart f 1/2 last_exit=270': $(printf '%s' "$W" | tr '\n' '|')"
printf '%s\n' "$W" | grep -qx "zone restart f 2/2 last_exit=270" || fail "zone boot f sin 'zone restart f 2/2 last_exit=270'"
printf '%s\n' "$W" | grep -q "zone restart f 3/" && fail "zone boot f: un tercer reinicio"
[ "$(printf '%s\n' "$W" | grep -cx 'zone boot end f estado=exited pag=0')" = 2 ] || fail "zone boot f: 2 corridas exited: $(printf '%s' "$W" | tr '\n' '|')"
[ "$(printf '%s\n' "$W" | grep -c '^zone boot end f ')" = 3 ] || fail "zone boot f: 3 corridas"
printf '%s\n' "$W" | grep '^zone boot end f ' | tail -1 | grep -qx "zone boot end f estado=maintenance pag=0" || fail "zone boot f no terminó en maintenance: $(printf '%s' "$W" | tr '\n' '|')"
printf '%s\n' "$W" | grep -q "zone leak" && fail "zone boot f: zone leak"
want "zone stat f" "zone stat f estado=maintenance restart=on-failure restarts=2/2 last_exit=270 halt=0 pend=0 proc=0"
zls f | grep -q " restart=on-failure restarts=2/2$" || fail "zone ls f sin restarts=2/2: $(zls f)"
zl f | grep -q "^zone list $ZF f estado=maintenance mem=0/16 .* prog=falla ip=- restart=on-failure restarts=2/2$" || fail "zone list f: $(zl f)"
ST=$(zstates $ZF)
[ "$ST" = "0>1 1>2 2>3 3>2 2>3 3>2 2>6 " ] || fail "zone-state de f: [$ST], esperaba 0>1 1>2 2>3 3>2 2>3 3>2 2>6"
echo "ok   (1) on-failure 2: falla corre 3 veces (2 reinicios automáticos, last_exit=270) y f queda maintenance (zone stat, zone ls, zone list restarts=2/2); zone-state [$ST]"

# (2) maintenance: boot 88, clear, clear otra vez 89; reinicio en segundo plano sin teclado
want "zone boot f" "zone fail 88 zona-en-mantenimiento"
want "zone boot f bg" "zone fail 88 zona-en-mantenimiento"
want "zone clear f" "zone clear f ok estado=defined restarts=0"
want "zone stat f" "zone stat f estado=defined restart=on-failure restarts=0/2 last_exit=270 halt=0 pend=0 proc=0"
want "zone clear f" "zone fail 89 zona-no-en-mantenimiento"
want "zone clear nada" "zone fail 30 zona-inexistente"
mf /m/b "name=b" "program=falla" "syscalls=1,5,28"
want "zone create /m/b" "zone created 2 b defined"
want "zone policy b on-failure 1" "zone policy b on-failure max=1 ok"
typewait "zone boot b bg" 100
# Sin teclear nada: el shell espera una tecla y el reinicio sale solo.
waitline "zone bg end b estado=maintenance pag=0" 300
has "zone restart b 1/1 last_exit=270" || fail "b sin 'zone restart b 1/1 last_exit=270'"
[ "$(clean | grep -c '^zone boot bg b pid=')" = 2 ] || fail "b tenía que arrancar 2 veces en segundo plano: $(clean | grep -c '^zone boot bg b pid=')"
[ "$(clean | grep -cx 'falla va')" = 5 ] || fail "falla tenía que correr 5 veces en total: $(clean | grep -cx 'falla va')"
waitline "zone bg fin mem=[0-9]* antes=[0-9]*" 100
B=$(clean | grep '^zone bg fin mem=' | tail -1)
[ "$(echo "$B" | sed 's/.*mem=\([0-9]*\) .*/\1/')" = "$(echo "$B" | sed 's/.*antes=//')" ] || fail "fuga en segundo plano: $B"
want "zone stat b" "zone stat b estado=maintenance restart=on-failure restarts=1/1 last_exit=270 halt=0 pend=0 proc=0"
want "zone clear b" "zone clear b ok estado=defined restarts=0"
echo "ok   (2) maintenance: zone boot (y bg) 88; zone clear -> defined restarts=0; otra vez 89; inexistente 30; b (falla) en segundo plano se reinicia sola sin teclado y pasa a maintenance, sin fuga ($B)"

# (3) on-failure con exit 0: no se reinicia
mf /m/p "name=p" "program=zpget"
want "zone create /m/p" "zone created 3 p defined"
want "zone policy p on-failure 2" "zone policy p on-failure max=2 ok"
typewait "zone boot p" 300
inwin "zone boot p" "zone boot end p estado=exited pag=0"
[ "$(win 'zone boot p' | grep -c '^zone boot end p ')" = 1 ] || fail "zone boot p: una sola corrida: $(win 'zone boot p' | tr '\n' '|')"
win "zone boot p" | grep -q "zone restart" && fail "zone boot p no debía reiniciarse"
want "zone stat p" "zone stat p estado=exited restart=on-failure restarts=0/2 last_exit=0 halt=0 pend=0 proc=0"
mf /m/h "name=h" "program=hola"
want "zone create /m/h" "zone created 4 h defined"
want "zone policy h on-failure" "zone policy h on-failure max=3 ok"
typewait "zone boot h" 300
inwin "zone boot h" "desde disco"
inwin "zone boot h" "zone boot end h estado=exited pag=0"
win "zone boot h" | grep -q "zone restart" && fail "zone boot h no debía reiniciarse"
want "zone stat h" "zone stat h estado=exited restart=on-failure restarts=0/3 last_exit=0 halt=0 pend=0 proc=0"
echo "ok   (3) on-failure con exit 0 (zpget y hola): exited, sin reinicio, restarts=0/2 last_exit=0"

# (4) always + zone halt manual: no se reinicia
mf /m/g "name=g" "program=gasta"
want "zone create /m/g" "zone created 5 g defined"
ZG=5
want "zone policy g always 5" "zone policy g always max=5 ok"
typewait "zone boot g bg" 100
waitline "gasta" 100
# gasta escribe `gasta` una sola vez al arrancar. Si sale después del prompt de
# `zone boot g bg`, el shell reimprime el prompt debajo (shell_reprompt), pero
# recién cuando llega la próxima tecla: ese prompt extra lo contaría el
# typewait siguiente y `want` leería la salida antes de tiempo (misma carrera
# que en qemu_obs02_test.sh, PR 100). Si `gasta` quedó después del último
# prompt, un ret con la línea vacía saca el prompt reimpreso y el suyo, y se
# esperan los dos con el shell en el prompt.
if ! idle; then
    [ "$(clean | tail -c 6)" = gasta ] || fail "tras gasta el serial no termina en 'gasta' ni en el prompt"
    before=$(prompts)
    mon "sendkey ret"
    for i in $(seq 600); do
        [ "$(prompts)" -ge $((before + 2)) ] && idle && break
        kill -0 "$QPID" 2>/dev/null || fail "qemu terminó esperando el prompt reimpreso"
        sleep 0.05
    done
    [ "$(prompts)" -ge $((before + 2)) ] && idle || fail "ret tras gasta: sin el prompt reimpreso y el propio (tope 30s)"
fi
typewait "spin 20" 100
want "zone stat g" "zone stat g estado=running restart=always restarts=0/5 last_exit=- halt=0 pend=0 proc=1"
want "zone halt g" "zone halted g pag=0" 100
typewait "spin 100" 300
waitline "zone bg end g estado=halted pag=0" 100
clean | grep -q "^zone restart g " && fail "g se reinició tras zone halt"
want "zone stat g" "zone stat g estado=halted restart=always restarts=0/5 last_exit=301 halt=1 pend=0 proc=0"
ST=$(zstates $ZG)
[ "$ST" = "0>1 1>2 2>4 " ] || fail "zone-state de g: [$ST], esperaba 0>1 1>2 2>4"
echo "ok   (4) always 5 + zone halt: g queda halted (halt=1, last_exit=301), ningún reinicio, zone-state [$ST]"

# (5) persistencia
want "zone save p" "zone save p ok autoboot=0 bytes=[0-9]*"
want "zone save f" "zone save f ok autoboot=0 bytes=[0-9]*"
typewait "fs cat /etc/zonas/p" 30
win "fs cat /etc/zonas/p" | grep -A2 -x "autoboot=0" | tr '\n' ' ' | grep -q "^autoboot=0 restart=on-failure max_restarts=2 $" || fail "/etc/zonas/p sin restart/max_restarts tras autoboot: $(win 'fs cat /etc/zonas/p' | tr '\n' '|')"
want "zone show p" "zone show p name=p program=zpget mem=16 procs=2 cpu=- cputot=- syscalls=1,5,6,7,8 ip=- autoboot=0 restart=on-failure max_restarts=2"
smf /etc/zonas/old $(GOOD_BODY old)
smf /etc/zonas/rb $(GOOD_BODY rb) "restart=sometimes"
smf /etc/zonas/mb $(GOOD_BODY mb) "max_restarts=99"
smf /etc/zonas/ob $(GOOD_BODY ob) "max_restarts=2" "restart=always"
typewait "zone disk" 50
inwin "zone disk" "zone disk old ok autoboot=0 sin-cargar"
inwin "zone disk" "zone disk rb fail 86 politica-invalida"
inwin "zone disk" "zone disk mb fail 87 max-restarts-invalido"
inwin "zone disk" "zone disk ob fail 73 manifiesto-corrupto"
inwin "zone disk" "zone disk p ok autoboot=0 definida"
inwin "zone disk" "zone disk f ok autoboot=0 definida"
typewait "echo apagar" 30
stop_qemu
echo "ok   (5) zone save p/f: restart=on-failure y max_restarts=2 después de autoboot (zone show); a mano: sin claves se lee, restart=sometimes 86, max_restarts=99 87, fuera de orden 73"

# ================= Arranque 2 =================
start_qemu
waitline "zone autoload ok cargadas=3 ya=0 rechazadas=3" 100
want "zone policy p" "zone policy p restart=on-failure restarts=0/2"
want "zone policy f" "zone policy f restart=on-failure restarts=0/2"
want "zone policy old" "zone policy old restart=never restarts=0/3"
want "zone show p" "zone show p name=p program=zpget mem=16 procs=2 cpu=- cputot=- syscalls=1,5,6,7,8 ip=- autoboot=0 restart=on-failure max_restarts=2"
want "zone show old" "zone show old name=old program=zpget mem=16 procs=2 cpu=- cputot=- syscalls=1,5,6,7,8 ip=- autoboot=0"
want "zone stat f" "zone stat f estado=defined restart=on-failure restarts=0/2 last_exit=- halt=0 pend=0 proc=0"
typewait "zone boot f" 900
W=$(win "zone boot f")
printf '%s\n' "$W" | grep -qx "zone restart f 2/2 last_exit=270" || fail "arranque 2: zone boot f sin el segundo reinicio: $(printf '%s' "$W" | tr '\n' '|')"
printf '%s\n' "$W" | grep '^zone boot end f ' | tail -1 | grep -qx "zone boot end f estado=maintenance pag=0" || fail "arranque 2: f no terminó en maintenance"
want "zone stat f" "zone stat f estado=maintenance restart=on-failure restarts=2/2 last_exit=270 halt=0 pend=0 proc=0"
for n in rb mb ob; do want "zone unsave $n" "zone unsave $n ok"; done
want "fs scrub" "fs scrub ok bloques=[0-9]*"
clean | grep -q "zone leak" && fail "zone leak en el arranque 2"
typewait "echo vivo" 30
has "vivo" || fail "el shell no respondió"
echo "ok   (6) tras reiniciar QEMU: p y f con on-failure max 2, old (sin claves) con never 3; f vuelve a dar 2 reinicios y maintenance"
echo "PASS: qemu_smf01_test"
