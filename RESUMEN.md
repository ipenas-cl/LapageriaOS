# WEB: servidor HTTP/1.0 mínimo en LapageriaOS

Rama `web-http`, base original `2b0d276` (PR 71, EX-15), rebasada sobre `main` `adea930` (PR 72, etapa 4). Pin de Copihue: v0.45.19 (`b5b3dcc`), el de main;
antes del rebase era v0.45.9. No se agregaron syscalls.

## Línea base (`2b0d276`, antes de tocar nada)

`make all`: `kernel.bin` 558118 B, `.bss` 463156 B, fin de imagen `0x4f955a`
(tope `0x800000`), `stage2.bin` 2518 B. `make qemu-test`: exit 0, **257
`ok`**, ningún `FAIL` (las 4 líneas con «FAIL» son `ok` que citan el texto de
error esperado); UEFI corrió.

## Dónde vive

Programa de usuario `src/user/httpd.lap`, hecho como `tcpeco`, con dos
diferencias: es un AXE2 del compilador (`--axe2`: cadenas en datos, búferes en
bss; un AXE1 no tiene página escribible para eso) y se compila con
`--checked` (lee bytes de la red). `tcp plant` lo graba como `httpd` (rama
aparte en `tcp_plant`: `tcp_plant_one` solo acepta AXE1 de hasta 4096 bytes).
Regla en el `Makefile`, `httpd_img.lap` en `.gitignore` y en `clean`.

Shell: `exec` → `sched_go` no vuelve hasta que salen los procesos, y no hay en
el árbol forma de tener el shell vivo a la vez (el shell no es un proceso).
Por eso httpd sale solo tras 60 s sin conexiones (el plazo máximo de la
syscall 18). Documentado en `docs/red.md`.

## `/estado`: qué muestra y por qué así

Elegí un servicio del kernel sin número nuevo: la syscall 7 con el nombre
reservado `@estado` no lee un archivo; `zone_sys_read` copia `ticks` y
`pmm_free` (dos u64, leídos con IF en 0, mismo instante) en los datos de E/S y
devuelve 16. La página de datos escrita al grabar es posible en AXE2, pero
daría una foto del momento de `tcp plant`: los ticks no avanzarían. Eso sería
inventar el valor.

- `ticks`, `segundos` (= ticks/100), `hz 100`: PIT desde el arranque, en vivo.
- `mem_libre_paginas` / `mem_libre_kib`: `pmm_free` en vivo (marcos de 4 KiB
  del pool del PMM), ya sin las páginas de httpd.
- `zona_ticks_cobrados`: syscall 28. **No es CPU usada**: con un proceso solo,
  la espera en `accept`/`recv` es un `hlt` dentro de la syscall en estado 2 y
  se cobra igual (la prueba vio 202 en 2 s esperando). En `exec` es la zona
  global, acumulada desde el arranque y de todos sus procesos. Primero lo
  llamé `cpu_zona_ticks`; lo renombré al ver ese número.
- `peticiones`: respuestas de este httpd, contando la actual.

Restricción: solo la zona global. En una zona `@estado` da -1 (negación de
ruta, cuenta en `niega`) y httpd contesta 503. La syscall 6 rechaza ese
nombre (-12 / -1). Un archivo `@estado` hecho desde el shell queda ilegible
por la 7.

## Prueba

`tests/qemu_http_test.sh` (`make qemu-http-test`, agregado a `make
qemu-test`): GET/HEAD, 404, 501, cuatro 400, consulta, conexión muda, dos
lecturas de `/estado` (ticks +202 en 2 s; memoria libre igual; cuadra con la
del arranque: 31456 = 31420 + 10 de httpd + 26 de fs/plant/net, el 26 igual en
dos corridas), 20 peticiones seguidas, salida a los 60 s con
`peticiones=32` = lo que contó el host, `tcp stat used 0`, y la corrida en una
zona con red (`/` 200, `/estado` 503, `niega` > 0, `pag=0`). ~2 min 15 s.


## Rebase sobre la etapa 4 (`adea930`, PR 72)

La rama se rebasó sobre `main` `adea930` (etapa 4: pin de Copihue v0.45.19,
syscalls 29 fork, 30 exec, 31 wait). El pin queda en **v0.45.19**
(`b5b3dcc87a3f8e30d468533b4e7ea682f9238947`, verificado en `build/copihue`).
Conflictos solo en `CHANGELOG.md` y `RESUMEN.md` (se conservaron las dos
entradas, WEB arriba); `zone.lap` y `tcp.lap` se juntaron solos. WEB no agrega
syscalls: usa la 7 con el nombre reservado `@estado`.

Sobre `adea930`: `kernel.bin` 656800 B, `.bss` 467540 B, fin de imagen
`0x5127f4` (tope `0x800000`), `stage2.bin` 2521 B (el de la etapa 4). `make
qemu-test` completo (incluye `qemu_fork_test.sh`, las pruebas UEFI y
`qemu_bigkernel_test.sh`): exit 0, **271 `ok`** (264 de la etapa 4 + 7 de la
prueba HTTP), ningún `FAIL`.

Las cifras de abajo son las de antes del rebase, sobre `2b0d276`.

## Lema de `/`

`GET /` muestra el lema exacto `LapageriaOS: Seguro por diseño. Observable. Escrito por un copihue.` (UTF-8, `Content-Type: text/html; charset=utf-8`, `Content-Length` 346 igual al cuerpo). `tests/qemu_http_test.sh` lo exige. Contra el httpd anterior la prueba falla: `FAIL: GET /: cuerpo sin el lema`. Después, `make qemu-http-test` exit 0. El CI instala `curl` junto a `socat`.



## Números

`kernel.bin` 558118 → 607284 B (+49166: `httpd_fill`, 1936 escrituras para
8997 B de AXE2); `.bss` 463156 sin cambios; fin de imagen `0x505568` (tope
`0x800000`); `stage2.bin` 2518 sin cambios. `make qemu-test`: exit 0, **264
`ok`** (257 + 7 de la prueba nueva), ningún `FAIL` ni `SKIP`; el resto de las
pruebas da lo mismo que en la base (también `qemu_tcp_test.sh`, con el
`tcp plant` que ahora escribe un archivo más).

## Avisos

- `nasm` dice `implicit DEFAULT ABS is deprecated` al armar httpd; sale igual
  con `cal` y `pag2` (es del compilador con `--axe2`), no es nuevo.
- El cambio de kernel es solo `zone.lap` (dos funciones y dos `if`) y la rama
  de `tcp_plant`. Al rebasar sobre la etapa 4 (`adea930`), `zone.lap` y `tcp.lap`
  se juntaron sin conflicto (aviso de antes del rebase).

---

# Etapa 4: pin de Copihue v0.45.19, y fork / espacios de direcciones / exec / wait

Rama `etapa4-fork-exec`, base `main` `2b0d276` (PR 71, EX-15, Copihue
v0.45.9). Sin push ni PR. `patches/` (dos parches de IDT-01) ya estaba sin
seguimiento al empezar: no se tocó ni se commiteó. No se tocó
`docs/seguridad.md` ni el tag `legacy-tempo`.

## Línea base (`2b0d276`, antes de tocar nada)

`make all` con v0.45.9: `stage2.bin` 2518 B (tope 4096), `kernel.bin` 558118 B,
`.bss` 463156 B, fin de imagen `0x4f955a` (tope `0x800000`, `KERNEL_IMAGE_MIB`
= 4), 1091 sectores. `make qemu-test`: exit 0, **257 `ok`**, ningún `FAIL` ni
`SKIP`; `qemu-uefi-test` y `qemu-uefi-blk-test` corrieron dentro (hay OVMF).

La primera corrida de la línea base, en el árbol de trabajo, la cortó el límite
de 10 minutos de la tarea en segundo plano (llevaba 223 `ok` sin `FAIL`, en
`qemu-uefi-test`). La cuenta de arriba es de una corrida completa en un worktree
aparte de `2b0d276`, con su propio compilador v0.45.9.

## Parte A: pin v0.45.9 → v0.45.19

Commits `dcd5ab3` (pin y docs) y `a07cc7c` (corrección de `parcpu`).

`COPIHUE_COMMIT ?= v0.45.19`. `git -C build/copihue rev-parse HEAD` después del
`make`: `b5b3dcc87a3f8e30d468533b4e7ea682f9238947`, el esperado. `ci.yml` no
tiene pin y no se le agregó. README, `docs/exec.md`, `docs/hr03-ahci-blk.md` y
`docs/PEDIDOS_COPIHUE.md` dicen el pin actual; las menciones históricas quedan.

### Qué rompió v0.45.19 y cómo se corrigió

**Ningún error de compilación.** Todo el `.lap` del árbol compila con v0.45.19
sin tocarlo. No me quedé en eso: comparé los listados `-S` de v0.45.9 y v0.45.19
del kernel, `stage2`, el cargador UEFI y los programas de usuario cuyo binario
cambió (`pag2`, `atk2`, `ataque`, `par`, `parcpu`, `traza`). `boot.bin`,
`hola`, `grande`, `cal`, `chk`, `zona`, los de UDP y TCP salen idénticos. Lo que
cambia:

1. **Lectura `*p` angosta, al ancho del tipo.** `stage2` leía 32 bits de un
   `*u16` (`mov eax, [eax]`) y recortaba enseguida (`movzx eax, ax`): ahora
   `movzx eax, word [eax]`, mismo valor. `atk2` (modo 111) y `ataque` (modo 97)
   leían 8 bytes de `*((1 << 63) as *u8)`, la lectura a propósito de una
   dirección no canónica: ahora 1 byte, sigue siendo #GP y las pruebas no miran
   los bytes de esa instrucción. `traza` hacía `emit(*(buf + i))` con 8 bytes en
   `rdi`; el kernel ya tomaba `& 255`, así que el carácter es el mismo.
2. **Aritmética angosta.** Desaparecen `movzx rax, al` / `mov eax, eax` después
   de `& 255` / `& 0xFFFFFFFF` (redundantes: 6 en el kernel, varias en `pag2`,
   `par`, `parcpu`, `ataque`, 1 en el cargador UEFI). Y en `parcpu`, después de
   `*(0x401C01 as *u8) - 48`: con v0.45.9 la resta se recortaba a 8 bits, con
   v0.45.19 es de 64. Con un dígito da lo mismo, pero dejé la intención
   explícita: `(*(0x401C01 as *u8) as i64) - 48` (`a07cc7c`; mismo binario, 669
   bytes).

Revisado en QEMU, no solo en `make all`: `make qemu-test` con v0.45.19 dio
**257 `ok`**, ningún `FAIL`; quitando los números, las 257 líneas `ok` son
idénticas a las de la línea base. `qemu-uefi-test` y `qemu-uefi-blk-test`
corrieron dentro y pasaron. `scripts/chksizes.sh` pasa (dentro de `make all`).

## Parte B: etapa 4

Commits `30f7d7b` (kernel, programas, Makefile y prueba), `37b360f` (docs) y el
último (RESUMEN, CHANGELOG y README).

### 1. Espacio de direcciones por proceso

**Ya estaba.** Cada proceso tiene su PML4 (`proc_tables`, antes dentro de
`proc_begin`, `sched.lap`); PML4[256..511] apuntan a una PDPT compartida sin bit
de usuario (`shared_init`, `attach_half`); `switch_to`, `exit_current` y
`sched_go` cargan CR3. Revisé la liberación: PML4, PDPT y PD salen de
`take_table` y cada PT nueva de `map_in` entra con `map_user` → `track`, así que
**todas** las tablas intermedias están en `proc_pages` y `release_proc` las
devuelve (`pml4 free` de la demo `sched`). No filtra: la prueba nueva mide el
pool del PMM (`fork free`) antes y después de fork, wait, exec y fork sin
memoria, y da el mismo número. Las dos tablas de la mitad compartida se toman una
vez en el primer exec de la sesión y se quedan (por eso la prueba mide después
de un `exec hola`). Que dos procesos ven memoria distinta en la misma va lo
prueba fork: `val` en `0x401000` vale 22 en el hijo y 33 en el padre.

**Ranuras: quedan en 2.** Las pilas de anillo 0 y de syscall de cada ranura son
fijas en la RAM baja (0x60000/0x68000, 0x70000/0x78000), cada una con su
página de guarda sin mapa (VM-01, `kguard_va`), y de 0x58000 a 0x90000 no queda
lugar. Subir a 4 u 8 pide mover esas pilas y sus guardas (y la prueba
`vm kguard`, que cuenta 8) y pasar a N los `[i64; 2]` de `sched.lap`,
`usermode.lap`, `udp.lap`, `tcp.lap` y `zone.lap`, con sus `pi > 1`. No lo hice.
Con 2 conviven un padre y un hijo; un segundo fork con el hijo vivo o zombi da
`FORK_E_NOSLOT` (probado).

Refactor (sin cambio de comportamiento): `proc_begin` = identidad, zona y
`proc_tables`; `build_image` = validación, `proc_begin` e `image_fill`;
`build_proc` = `proc_begin` y `legacy_fill`; `exec_prepare` usa `exec_take`
(`exec.lap`). Las tres piezas se reusan en fork y en exec desde anillo 3.

### 2. fork con copia (syscall 29)

`src/kernel/copihue/fork.lap`: `sys_fork`, `fork_space` → `fork_pdpt` →
`fork_pd` → `fork_pt` → `fork_page`. Toma la otra ranura, un pid nuevo
(`next_pid`: 3, 4, ...; 1 y 2 siguen siendo los de las ranuras que arma el
shell), la zona del padre (`zone_acquire`: cuenta en su tope de procesos) y
tablas nuevas; recorre PML4[0..255] del padre y cada hoja con bit U va a un
marco nuevo, copiado por `fork_buf` (lectura con el CR3 del padre, escritura con
el del hijo), con los permisos de la hoja del padre (texto RX, datos RW+NX). Cada
marco y cada PT nueva queda en `proc_pages` del hijo, así que `release_proc` los
libera. El hijo arranca en la instrucción que sigue al `syscall`, misma pila y
`rbp`, `rax` = 0 (como un `yield`). **Copia real, no COW** (COW queda
pendiente). Si algo falla, `release_proc(hijo)` devuelve lo tomado.

### 3. exec desde anillo 3 (syscall 30)

`fork.lap`: `sys_exec`, `uexec_name`, `uexec_load`, `uexec_size_err`. El nombre
se lee byte a byte validando cada dirección (`uptr_range_ok` y la hoja con P y
U); en una zona se resuelve en su raíz (`zone_resolve`, como las syscalls 6 y
7). Reusa `exec_hdr` y `exec_take` de `exec.lap` y `proc_tables` +
`image_fill` / `legacy_fill` de `sched.lap`. La imagen nueva se arma en tablas
nuevas con la vieja intacta; si falla, se devuelven las páginas nuevas y el
proceso sigue con la suya. Si sale bien: CR3 nuevo, todas las páginas viejas
(imagen, pila, E/S, las de la syscall 8 y las tablas) vuelven al PMM, mismo pid,
misma zona, pila nueva en cero, arranca en la entrada del archivo. El kernel
imprime `uexec pid=N old=K freed=K`.

### 4. wait y exit (syscalls 31 y 5)

`sched.lap` `exit_current(code)`: guarda `code` (`rdi & 255` desde la syscall 5;
`256 + vector` si lo mata una excepción, `user_kill`, para que no se confunda).
Con el padre vivo la ranura queda zombi (estado 5) con pid y código, y el padre
que espera (estado 6) se despierta; sin padre queda libre. `release_proc` deja
huérfanos a los hijos (`orphan_children`: un zombi se libera) y al volver al
shell no quedan zombis (`reap_all`). `fork.lap` `sys_wait(pid, ptr, flags)`: pid
concreto o -1; recoge un zombi, escribe el código en `*ptr` (validado: regiones
del proceso y hoja con P, U y W) y devuelve el pid. Con el hijo vivo: con
`flags & 1` da `WAIT_E_ALIVE`; sin él duerme (`wait_park`, estado 6, marco que
vuelve a ejecutar el `syscall`, como `udp_park`). Si no hay otro proceso que pueda
correr (el hijo duerme en `recv`), devuelve `WAIT_E_ALIVE` en vez de dormir.

### 5. Códigos (sshhole)

Cada uno con nombre (`const` en `fork.lap`) y ninguno se pisa con `-1` (la zona
lo niega), `-2` (escape) ni los de `zone.lap`: `SYS_E_CTX` -39; `FORK_E_NOMEM`
-40, `FORK_E_NOSLOT` -41, `FORK_E_QUOTA` -42, `FORK_E_NPROC` -43, `FORK_E_MAP`
-44; `EXEC_E_NOENT` -50, `EXEC_E_FORMAT` -51, `EXEC_E_TOOBIG` -52,
`EXEC_E_CORRUPT` -53, `EXEC_E_NOMEM` -54, `EXEC_E_FAULT` -55, `EXEC_E_IO` -56,
`EXEC_E_QUOTA` -57, `EXEC_E_NAME` -58; `WAIT_E_NOCHILD` -60, `WAIT_E_ALIVE` -61,
`WAIT_E_NOENT` -62, `WAIT_E_NOTCHILD` -63, `WAIT_E_FAULT` -64, `WAIT_E_ARG`
-65. Tabla en `docs/exec.md`.

`zone fork nombre` (`zone.lap`, `zone_fork`) agrega 3, 29, 30 y 31 a la máscara
de una zona. `fork plant|nomem|free` es el comando de prueba del shell
(`cmd_fork`): escribe los programas, corre `fork` con el pool vacío
(`pmm_edge_drain` / `pmm_edge_refill` de VM-01) e imprime el pool.

Programas nuevos (AXE2 del compilador, `--axe2 --sizes`, `chksizes.sh` con
`entry` y `data_at`): `src/user/fork.lap`, `fwait.lap`, `fexec.lap`,
`fhijo.lap`; sus `*_img.lap` se generan y están en `.gitignore`.

## Qué prueba cubre cada cosa

`tests/qemu_fork_test.sh` (`make qemu-fork-test`, y en `make qemu-test` después
de `qemu_ahci_fs_test.sh`):

| Qué | Línea que exige |
|---|---|
| fork: hijo ve 0 y la copia | `fork child before=33`, `fork child after=22` |
| pids distintos, el padre ve el del hijo | `fork parent child=C` (C ≥ 3), `fork child pid=C`, `getpid C`, `fork parent pid=1`, `getpid 1` |
| sin ranura | `fork again err=-41` |
| wait bloqueante y código | `fork wait=C code=7` |
| misma va, memoria distinta | `fork parent val=33` |
| no filtra | `fork pmm free=` igual antes y después (también tras fwait, fexec y nomem) |
| wait sin hijos / inexistente / no hijo / pid malo / vivo / puntero al kernel | `fwait nochild=-60`, `fwait noent=-62`, `fwait notchild=-63`, `fwait arg=-65`, `fwait alive=-61`, `fwait fault=-64` |
| wait(-1) | `fwait got=W code=7` con W = `fwait child=W`; luego `fwait after=-60` |
| exec que falla, la imagen sigue | `fexec noent=-50`, `fexec format=-51`, `fexec toobig=-52`, `fexec fault=-55`, `fexec alive` |
| exec que sale bien | `uexec pid=1 old=K freed=K` (K > 0), `fhijo ok`, `fhijo pid=1`, `fhijo val=44`, `fhijo stack=0`; ninguna línea `fexec ...` después de `uexec`, nunca `fexec after exec` |
| fork sin memoria | `fork nomem drained=N free=0`, `fork fail err=-40`, `fork parent alive`, `fork nomem ok`, pool igual, `echo` responde |
| zona sin fork en la máscara | `fork fail err=-1`, `fork parent alive` |
| fork dentro de una zona | `zone fork ok`; `fork wait=C code=7`, `fork parent val=33`, `zone exec ok` |
| cuota de zona llena | `fork fail err=-42`, `fork parent alive`, `zone exec ok`, `zone ... zq ... pag=0` |

No probados en QEMU: `FORK_E_NPROC` (no hay comando para bajar el tope de
procesos de una zona a 1), `FORK_E_MAP`, `EXEC_E_CORRUPT` / `EXEC_E_IO` /
`EXEC_E_NOMEM` / `EXEC_E_QUOTA` / `EXEC_E_NAME`, y `wait` cuando el hijo duerme
en `recv`.

## Línea FAIL contra el código viejo

`tests/qemu_fork_test.sh` contra la imagen de `2b0d276` (worktree aparte):

    FAIL: fork plant: unknown command: fork (try 'help')

Como eso solo dice que falta el comando, metí además `fork.axe` (el de esta
rama) en la imagen vieja en el lugar de `chk` (`mkaxe.sh -a fork.axe
chk_img.lap chk_fill`, sin tocar el kernel viejo) y lo corrí con `exec chk`:

    fork child before=33
    fork child after=22
    getpid 1
    fork child pid=1
    exit pid=1 freed=8

La syscall 29 no existe: cae en "desconocida, devuelve 0", el único proceso
cree ser el hijo, no hay padre. En la prueba nueva eso da `FAIL: el padre no
imprimió el pid del hijo`. `fwait` y `fexec` fallarían igual (31 y 30 devuelven
0).

## Resultado

`make qemu-test` en la rama con todo (código del último commit):
exit 0, **264 `ok`** (257 de la línea base + 7 de `qemu_fork_test.sh`), ningún
`FAIL` ni `SKIP`. Quitando los números, las 257 líneas viejas son idénticas a
las de la línea base. `qemu-uefi-test` y `qemu-uefi-blk-test` corrieron dentro y pasaron.
`scripts/chksizes.sh` pasa para todos los AXE2 dentro de `make all`.

## Tamaños

| | línea base (`2b0d276`, v0.45.9) | pin v0.45.19 | etapa 4 |
|---|---|---|---|
| `stage2.bin` (tope 4096) | 2518 | 2521 | 2521 |
| `kernel.bin` | 558118 | 558118 | 607634 |
| `.bss` | 463156 | 463156 | 467540 |
| fin de imagen (tope `0x800000`) | `0x4f955a` | `0x4f955a` | `0x5067e6` |
| sectores del kernel (tope 8192) | 1091 | 1091 | 1187 |

`stage2.bin` +3 B por el pin (la lectura de `*u16`), no por la etapa 4.
`kernel.bin` +49516 B: casi todo son los cuatro programas embebidos
(`fork_fill` ... `fhijo_fill`, unos 5 bytes de kernel por byte no nulo) y el
código de `fork.lap`. `.bss` +4384 B: `fork_buf` (4096), `ux_old` (256),
`proc_ppid` y `proc_xcode`. Queda margen de sobra en la región de 4 MiB.

## Pedidos a Copihue · Lenguaje

- **Dos valores de vuelta de una syscall.** `wait` tiene que devolver el pid y el
  código de salida. `syscall(...)` en anillo 3 devuelve solo `rax`, y una
  `syscall fn` del kernel también. Hoy va por un puntero de usuario que el
  kernel tiene que validar (`user_w8_ok`). Ejemplo mínimo de lo que serviría:

      // anillo 3
      let (pid, code) = syscall2(31, 0 - 1, 0);   // rax y rdx
      // kernel
      syscall fn sys_user(nr: i64, a1: i64, ...) -> (i64, i64) { ... }

  Rodeo usado: `wait(pid, ptr, flags)` con `ptr` validado.

Lo demás alcanzó: `const` negativas (`const FORK_E_NOMEM = -40;`), `syscall(n,
a1..a3)` en anillo 3, punteros `*u64` a las tablas, `write_cr3`. Sin `unsafe`,
sin `asm` nuevo y sin tocar el compilador.

## Qué no se hizo

- COW: fork copia cada página.
- Más de 2 ranuras (ver arriba por qué).
- El hijo no hereda sockets UDP/TCP; exec sí los conserva.
- Un `wait` que duerma sin otro proceso listo: devuelve `WAIT_E_ALIVE`.
- Mientras exec arma la imagen nueva, la vieja y la nueva cuentan juntas en la
  cuota de la zona.
- `FORK_E_MAP` si un `track` del hijo fallara a mitad de `fork_page`, la PT que
  ya entró al PD del hijo no se registra (no puede pasar: el hijo tiene las
  mismas páginas y tablas que el padre, que cupo en 32).
- Commits: fork, wait y exec van en un solo commit de kernel porque comparten
  `fork.lap`, los estados nuevos de `sched.lap` y los cuatro programas; no hay
  un commit intermedio que compile con solo uno de los tres.
