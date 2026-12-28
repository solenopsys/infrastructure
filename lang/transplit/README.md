# transplit

Транспилятор **Script Z (`.sz`)** и **UI Script Z (`.xz`)** в компактный JavaScript для `zRun` и `platform/converged/native` (плюс legacy-поддержка `ts`/`tsx`/`jsx`).

## Быстрый старт

```bash
# Собрать transplit-z и прогнать тесты через ядро Z
lang/Z/z build ...
# Или напрямую:
lang/transplit/zig-out/bin/transplit-z file.sz
lang/transplit/zig-out/bin/transplit-z component.xz --jsx-factory=__h
```

## Архитектура

- `src/z/lexer.zig`, `src/z/ast.zig`, `src/z/parser.zig`: чистый zero-dependency фронтенд семейства Z с поддержкой профилей `.sz`, `.xz` (JSX), `.cz`.
- `src/z/emit_js.zig`: генерация компактного JS под подмножество `zRun` (`union`/`match`, `error`/`try`/`catch`, `orelse`, `for (i in a..b)`, шаблонные строки, JSX → `__h(tag, props, children)`).
- `src/z/cli.zig`: автономная утилита `transplit-z`, используемая системой сборки `lang/Z/driver.nz`.
