# EX-13: pin de Copihue v0.45.5 (desde v0.45.1)

Rama `ex-13-copihue-0455`, base `origin/main` 30c28a5. Copihue v0.45.5, commit
`41bfa50449aa9d0ad5fe15c7fee7750bebd0a379` (salta v0.45.2–v0.45.4). Tras borrar
`build/copihue` y correr `make`, `git -C build/copihue rev-parse HEAD` devolvió
ese commit.

## Qué arranca (probado en QEMU)

- `make qemu-test`: 235 `ok`, sale con 0, incluido `stage2_big_test`.
- `make qemu-uefi-test`: ok (cargador, kernel de 535886 bytes leído de la ESP,
  E820, PIT, shell, caso sin kernel.bin).
- `make qemu-uefi-blk-test`: ok.
- `make copihue-gaps-test`: ok.

## Tamaños

| | v0.45.1 | v0.45.5 sin cambios | v0.45.5 con EX-13 |
|---|---|---|---|
| `kernel.bin` | 535886 (1047 sect.) | 539982 (1055 sect.) | 535886 (1047 sect.) |
| fin del texto (`nx_text_pad`) | `0x7FFF9` (7 bytes de margen) | `0x80031` | `0x7FF42` (190 bytes de margen) |
| `stage2.bin` | 1990 | 1990 | 1990 |
| `loader.bin` (UEFI) | 6227 | — | 6227 |

La .bss no cambió (444532 bytes); la imagen termina en `0x4EF5C2`.

## Cambios

1. `COPIHUE_COMMIT ?= v0.45.5` en el Makefile. `ci.yml` no fija versión: corre
   `make all` (paso "Build image (fetches Copihue at the tag pinned in the
   Makefile)") y `make qemu-test`, así que el pin del Makefile basta.
2. El árbol compila sin errores con v0.45.5 (kernel, arranque, cargador UEFI,
   programas de usuario, `tests/copihue`). No hay `return &...`; el único
   `= &nombre` es `&idle_loop` (dirección de función).
3. Tamaño: con v0.45.5, cada `idt[n].campo = v` y `tr_ring[slot].campo = v`
   (arreglos globales de structs) emite unos 4 bytes más (`imul`/`lea`/`add` más
   dos `mov`, en vez de `push`/`pop`). Son 14 escrituras, +56 bytes, y el texto
   pasaba de `0x80000`. El `align 4096` sumaba 4 KiB y `stage2_big_test` (kernel +
   .bss deben dejar un trozo de 64 KiB bajo 1 MiB) se quedaba sin nada que
   comparar. Lo único que cambió en el asm fueron esas 14 escrituras (diff contra
   el kernel compilado con v0.45.1). `set_gate` (idt.lap) y `trace_hit_z`
   (trace.lap) toman ahora `let g: *IdtEntry = &idt[n]` / `let e: *TrEv =
   &tr_ring[slot]` una vez y escriben con `->`, como `net.lap` con sus
   descriptores.
4. Docs: README (pin y viñeta EX-13), `docs/PEDIDOS_COPIHUE.md` (encabezado y
   sección EX-13), `docs/exec.md`, `docs/hr03-ahci-blk.md`, CHANGELOG.

## Qué falta

- Las novedades de v0.45.x (struct por valor como retorno, `-> str`, `-> []T`,
  `str`/`[]T` como campo, `out: *P`) siguen sin usarse en el kernel.
- El margen del texto bajo `0x80000` es de 190 bytes. Cualquier cambio de
  código que lo supere suma 4 KiB y rompe `stage2_big_test`.

## Gaps de lenguaje (Copihue v0.45.5, sin parchear)

- En freestanding no se comprueba el índice de un arreglo **global** de structs:
  en el asm de `set_gate` no hay comparación ni trap, ni con `idt[n].campo` ni con
  `&idt[n]`. En el árbol los índices están acotados a mano (`slot = tr_head & 63`;
  `set_gate` recibe vectores `< 48`, y `net.lap` limita la línea a 1..15).
- El escape de una dirección del frame por un global, un campo, `*p` o una
  llamada todavía no se detecta (v0.45.5 solo detecta el `return`). El árbol no
  lo hace.
