# Detonation

A single-node prototype of services built on Revolution, including bootstrap, monitoring, routing, and block placement.

Run `zig build test` for host tests or `zig build qemu-test` for the QEMU integration test. The latter requires `qemu-system-aarch64`.

## Кластерный API наблюдения

Ручной запуск из `platform/detonation`:

```sh
zig build qemu-management -Dvsr-kv=true -Dmanagement-dir=zig-out/management
```

Стенд оставляет три диска в указанном каталоге и печатает адрес WT.
`management.json` содержит порт, ALPN, путь к CA и токен для поля
`auth` в вызове NRPC. Файл доступен текущему пользователю и удаляется при
остановке стенда. Диски используются повторно при следующем запуске.

`Gates` принимает NRPC поверх WT/QUIC на порту 4434 с ALPN
`solenopsys-rpc/1`. Первый метод `cluster.snapshot` доступен только для
чтения. Он возвращает JSON в существующем `Envelope/Frame`, так что клиент
Organic может обратиться к нему через `nrpc.call` с `service: "cluster"`,
`method: "snapshot"`, `args: []` и `auth`.

Каждый узел примерно раз в секунду передаёт другим узлам снимок через WT.
Monitor возвращает зарегистрированные `RutineSet`, их наблюдаемое состояние,
желаемое состояние набора Ptah, число vCPU, размер и занятость арены KV,
размер области состояния, номер операции и счётчики выполнения обработчиков.
`handler_ns` измеряет время внутри обработчика за `sample_interval_ns`.
Оно включает ожидание I/O внутри вызова. Эта величина не измеряет загрузку
всех vCPU гостя. Поля арены и области состояния описывают выделенные ресурсы
KV, а не весь RAM и диск узла.

Отчёты хранятся в памяти каждого Monitor. Возраст вычисляется по часам
получателя. Через четыре секунды без отчёта запись получает `stale` и
сохраняет последнее известное состояние. Узел без отчёта получает `unknown`.
Сводка `totals` учитывает только узлы со свежим отчётом. Метрики не участвуют
в кворуме VSR.

```sh
zig build qemu-management-test -Dvsr-kv=true -Dmanagement-test=true
```

Проверка использует хостовый NRPC-клиент того же протокола, что Organic,
и прокси UDP с привязкой к loopback для виртуального Ethernet QEMU.
Тестовый сертификат подходит только стенду. Тест штатно проверяет отказ
с неверным токеном, отчёты трёх узлов, работающий набор Ptah и отметку
`stale` после остановки одного узла.
