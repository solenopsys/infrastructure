# fujin-ast

Изолированный Zig-модуль лексера, плоского AST (Data-Oriented, в стиле `std.zig.Ast`) и парсера для языка смарт-контрактов Fujin (`.fjc`).

## Возможности

- **Zero-dependency**: чистый Zig 0.17 без C-зависимостей и без `f64` в лексере.
- **Data-Oriented AST**: плоские буферы `MultiArrayList(Token)`, `MultiArrayList(Node)` и `extra_data: []u32` с типизированными индексами `NodeIndex` / `TokenIndex` — предсказуемая память и быстрая интеграция с последующими проходами (имена, типы, эффекты, границы, LLVM IR).
- **Полное покрытие синтаксиса новой спецификации Fujin**:
  - `import { ... } from "..."`, `export`, `type`, `function`
  - Примитивы, массивы `T[N]`, строки `string[N]`, записи `{ ... }`, размеченные суммы `{ kind: "..." } | ...`, `T | null`
  - `const` / `let`, `if` / `else`, `match (x.kind) { "tag" => { ... } }`, `for (i in lo..hi)`, `break`, `continue`, `return`, `=`, `+=`, `-=`
  - Pratt-парсер выражений с точными приоритетами из `docs/lang/values.md` и явным запретом цепочек сравнений (`a < b < c`)
  - Ограничение глубины вложенности и структурированные диагностики без паник

## Запуск тестов

```bash
zig build test
```
