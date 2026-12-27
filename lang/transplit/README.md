# transplit

Изолированный Zig-модуль для преобразования TypeScript, TSX и JSX в JavaScript.
`src/stubs.zig` содержит временные типы, которые заменяют зависимости от
runtime, bundler и JSC; по мере отделения компилятора эти заглушки удаляются.

Сборка: `./build.sh` (Zig 0.17).
