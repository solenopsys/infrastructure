# Revolution Build Testing Tools (`tools/testing`)

Реализация четырёх утилит быстрой проверки кода из [work/testing-tools.md](../../work/testing-tools.md) в виде нативных модулей Z и Routine внутри тестового `RoutineSet` Revolution (Owner `rt.Runtime`), с контентно-адресуемым хранением в Behemoth и COW-снимками Buddy.

## Компоненты

1. **Выбор повторных проверок · Incremental Checking** ([src/incremental.nz](src/incremental.nz))
   - Формирует канонические блоки входов по хешам для `lean_proof`, `routine_test` (`x86_64`, `aarch64`, `riscv64`) и `model_check`.
   - Ищет готовые результаты в Behemoth (`behemoth.Store`) по хешу блока входов; при изменении только ARM64 переиспользует результаты `x86_64`, `riscv64` и общих доказательств Lean.
   - При неполном списке зависимостей принудительно перезапускает проверку; прерванные запуски не кешируются.
   - Запускает готовые задания через `RoutineSet` (Coordinator + Worker Routine) под управлением Owner, приоритизируя регрессионные тесты, и в отчёте указывает конкретную изменившуюся зависимость.
   - Поддерживает разбор графа зависимостей `lang/Z/z plan`.

2. **Генерация тестов · Property-based Testing** ([src/proptest.nz](src/proptest.nz))
   - Детерминированный генератор данных и команд по схемам Z/Metagraph (`generateFromSchemaJson`) и последовательностей операций Buddy (`generateBuddySequence`, `boundaryBuddySequence`).
   - Изолированный тестовый `RoutineSet` (`BuddyTestHarness`): Owner маршрутизирует команды проверяемой Routine, а обращения к внешним сервисам — тестовым mock-Routine с заданными ответами; рабочая конфигурация Owner не меняется.
   - `EventLog` записывает входы, ответы сервисов, тики таймера и порядок событий в Behemoth.
   - `runCrossArchComparison` запускает одинаковый набор входов на `x86_64`, `aarch64` и `riscv64` и сравнивает результаты.

3. **Воспроизведение и сокращение сбоя · Shrinking** ([src/shrinker.nz](src/shrinker.nz))
   - `FailureBlock` в Behemoth со ссылками по хешу на бинарник, COW-снимок памяти (`CowSnapshot` по страницам 4 КиБ в [src/block_store.nz](src/block_store.nz)), тестовые данные и журнал событий.
   - Сначала подтверждает воспроизведение исходного сбоя (если не воспроизводится — сохраняет исходную запись с флагом `reproducible = false`).
   - Сокращает группы команд (ddmin), одиночные операции и лишние поля данных, восстанавливая COW-снимок перед каждой попыткой и сохраняя сокращение только при повторении того же нарушения.
   - Работает как Routine (`runShrinkerRoutine`) и формирует структурированный `LlmReport` (JSON) с хешем сокращённого сценария, нарушенным свойством, ожидаемым и фактическим результатами.

4. **Проверка взаимодействия Routine · Model Checking** ([src/modelcheck.nz](src/modelcheck.nz))
   - Извлекает допустимые связи и типы команд из `RoutineSet` (`RoutineTopology`).
   - Параллельный перебор границ состояний по ядрам с контролем глубины, времени и памяти; в отчёте различает `exhaustive`, `depth_limit`, `time_limit`, `memory_limit` и `violation`.
   - Встроенные модели: `OwnerTransferModel` (запись прежнего владельца после передачи исключительного права), `VsrModel` (подтверждение разных значений для одной позиции журнала) и `RoutineSetDeadlockModel` (взаимная блокировка).
   - Повторяет контрпримеры, выразимые командами Revolution, на реальном `rt.Runtime` / `ipc_abi`.

5. **Режимы сборки и оркестратор** ([src/routines.nz](src/routines.nz), [src/acceptance.nz](src/acceptance.nz), [src/main.nz](src/main.nz))
   - Режимы `after_edit`, `extended` и `replay_failure`.
   - Полный набор приёмочных тестов из `work/testing-tools.md`.

## Сборка и запуск

Из корня репозитория:

```sh
# Запустить все юнит-, интеграционные и приёмочные тесты
./lang/Z/z build tools/testing test

# Собрать CLI-утилиту и запустить сквозную демонстрацию
./lang/Z/z build tools/testing cli
./tools/testing/zig-out/z/testing demo

# Отдельные команды CLI
./tools/testing/zig-out/z/testing buddy-e2e
./tools/testing/zig-out/z/testing modelcheck deadlock --buggy --workers=4
./tools/testing/zig-out/z/testing modelcheck owner --workers=4
./tools/testing/zig-out/z/testing modelcheck vsr --buggy --workers=4
./tools/testing/zig-out/z/testing mode after-edit
```
