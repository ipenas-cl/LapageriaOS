# IDT-01: interrupciones reales (IDT, PIC, PIT, teclado)

Rama `idt-01-pit-teclado`, base `origin/main` 43f82c3 (EX-13b). Copihue
v0.45.6, commit `b3c5d39c3597e096db4d40d5dc64c3573927329c`: `git -C
build/copihue rev-parse HEAD` devolvió ese commit antes de la corrida final.

## Revisión: lo que ya estaba y se reutilizó

Al revisar `main`, los puntos 1–5 ya estaban hechos y probados. No se tocó
código del kernel.

- `src/kernel/copihue/idt.lap`: `idt: [IdtEntry; 48]`, `idtr.limit = 48*16-1`,
  puertas de 64 bits con selector 0x18. Excepciones 0–31 con `interrupt fn`
  (`PfFrame` para las que traen código de error: 8, 10–14, 17, 21, 29, 30).
  `exc_report` imprime vector, nombre, `err=` y, en #PF, `cr2=`. `user_exc`
  mata solo al proceso si viene de anillo 3; `cpu_fault` detiene el kernel en
  anillo 0 (NMI, #DF y #MC siempre fatales). El arreglo cubre 0–47: `idt[32]`
  y `idt[33]` están dentro de rango.
- `pic_remap`: maestro a 32, esclavo a 40, máscara maestro `0xFC` (IRQ0 e IRQ1).
- `pit_init(100)`: canal 0, modo 3, divisor 11931 (~100,007 Hz). `irq_timer`
  suma `ticks` y manda EOI a 0x20.
- `src/kernel/copihue/keyboard.lap`: `irq_kbd` (vector 33) lee 0x60, traduce set
  1 a ASCII (dígitos, letras, símbolos, Shift, espacio, Enter, retroceso), lo
  pone en un anillo de 128 bytes y manda EOI. `read_line` (shell.lap) hace eco
  con `putc`, que escribe en VGA y en COM1.
- `sti` al final de `idt_init`.

## Lo único que faltaba, y el cambio

`qemu_shell_test.sh` comprobaba que IRQ1 entrega teclas (`kbd_irqs >= 8`) y,
de forma implícita, el eco de los comandos. No afirmaba que una tecla concreta
llegue como ASCII a la consola. Caso nuevo, justo tras el primer prompt:

- `sendkey k`, `sendkey shift-b`, `sendkey shift-1`, sin Enter.
- La última línea de COM1 debe ser exactamente `lapageria> kB!`. Sin Enter no
  hay salida de comando: solo puede venir del eco de `read_line`. Cubre
  minúscula, Shift+letra y Shift+dígito.
- Después `sendkey ret` (el shell contesta `unknown command`); los casos que
  siguen no cambian.

Salida: `ok   sendkey k shift-b shift-1 -> 'kB!' on COM1`.

## Qué arranca (probado en QEMU)

- `make qemu-test`: 236 `ok` (235 previos + el nuevo), sale con 0, incluido
  `stage2_big_test`, `qemu_uefi_test` y `qemu_uefi_blk_test` (OVMF presente).
  PIT: `ticks 100 -> 200 in 1008 ms`, luego `ticks` 485. `kbd_irqs` 163.
- `make copihue-gaps-test`: ok (3 casos).

Nota: `build/copihue` había quedado compilado en v0.45.5 (`41bfa50`) y el
Makefile solo lo rehace si falta el binario. Se movió a
`build/copihue-41bfa50-v0.45.5` (no se borró), se recompiló v0.45.6 y se corrió
todo de nuevo; los números de arriba son de esa corrida.

## Tamaños

| | antes (main) | IDT-01 |
|---|---|---|
| `kernel.bin` | 535886 (1047 sect.) | 535886 (1047 sect.) |
| `stage2.bin` | 1990 (máx. 4096) | 1990 |
| bss / fin de imagen | 444532 / `0x4EF5C2` | igual |

Sin código nuevo en kernel ni en stage2: no se consume margen.

## Qué falta

- Sin APIC ni IOAPIC; el esclavo del PIC sigue enmascarado (las IRQ 8–15 solo
  hacen EOI si llegan).
- El teclado no traduce teclas extendidas (`E0`: flechas, etc.), Ctrl, Alt ni
  Bloq Mayús; solo se descartan.
- No se probó en QEMU una excepción de anillo 0 distinta de #PF/#UD que detenga
  el kernel (los casos de anillo 0 cubiertos son `pf` y `ud2`).

## Copihue

Nada que pedir: todo se hizo con `interrupt fn` y lo ya existente. No hay
entrada nueva en `docs/PEDIDOS_COPIHUE.md`.
