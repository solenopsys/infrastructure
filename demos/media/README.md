# Голосовой шлюз для Revolution

Первая версия исходников. Модуль Zig `media-gateway` предназначен для подключения к Owner. Сборочная цель — статическая библиотека. Загрузочного образа и отдельного HTTP-сервера здесь нет. Код ещё не собирался и не проходил проверку совместимости.

## Состав

- [dialog.zig](src/sip/dialog.zig) реализует входящую и исходящую стороны SIP/UDP. Маршрут выбирается по известному адресу и порту источника и номеру To. Поле scope берётся из конфигурации маршрута. Для SIP нужен изолированный сегмент с доверенным транком. Проверка адреса сама по себе не аутентифицирует отправителя.
- [peer.zig](src/rtc/peer.zig) связывает ICE, DTLS, SRTP и SCTP в одном соединении. [SDP](src/rtc/sdp.zig) рассчитан на один аудиотрек Opus с динамическим payload type, RTCP mux и необязательную секцию данных на том же транспорте. Браузер присылает offer, шлюз отправляет ему answer. Для OpenAI шлюз создаёт offer и канал oai-events. Кандидаты включаются в SDP после завершения сбора.
- [dtls.zig](src/rtc/dtls.zig) обрабатывает рукопожатие и передаёт ключи напрямую в SRTP. Поддерживается ограниченный профиль DTLS 1.2 с ECDHE-ECDSA P-256, AES-128-GCM, SHA-256, EMS и SRTP_AES128_CM_HMAC_SHA1_80. Удалённый сертификат привязан к SHA-256 fingerprint из доверенного SDP. Реализация экспериментальная. Интероперабельность, обработку потерь и безопасность нужно проверить до применения на реальных звонках.
- [stream.zig](src/media/stream.zig) переносит сжатые Opus-кадры между RTP и SRTP. Для каждого направления ведётся собственная последовательность и шкала времени. Поздние и повторные пакеты отбрасываются. [RTCP](src/media/rtcp.zig) формирует отчёты SR/RR с SDES для WebRTC. Отдельного jitter buffer и транскодера нет.
- [app.zig](src/app.zig) подключает [RutineSet](src/routine.zig) к выделенному NetworkBus. [network.zig](src/network.zig) разбирает Ethernet, ARP и IPv4/UDP. Предполагаются фиксированный MAC следующего узла и таблица адресов соседей, MTU 1500, без фрагментации IP.

## Распределение работы

[Application](src/app.zig) создаёт пять дескрипторов [RutineSet](src/routine.zig). Для каждого обработчика нужен один исполнитель. Один Runtime Revolution обходит обработчики последовательно. Для параллельной работы используются отдельные Owner с собственными RouterBus в общем адресном пространстве.

| Роль | Владеет | Что передаёт |
|---|---|---|
| [sip](src/gateway.zig) | NetworkBus, порты, SIP-диалоги, таблица вызовов и RTP абонентов | Запросы политики, пакеты, команды соединений, заполненные буферы записи |
| [webrtc](src/workers/webrtc.zig) | Peer браузера, провайдера и транскрипции, таймеры ICE/DTLS/SCTP | UDP, аудио Opus, SDP, события канала |
| [policy](src/workers/policy.zig) | Байткод zRun и контекст исполнения правил | Решение о приёме вызова и переводе на оператора |
| [llm](src/workers/llm.zig) | Пул подключений HTTPS, формирование multipart, таймауты и повторное подключение | Ответ SDP или ошибка по конкретному соединению |
| [recording](src/workers/recording.zig) | Упаковка закрытых буферов Opus в WebM | Готовые сегменты в порядке поступления |

[Очереди](src/workers/mail.zig) между CPU рассчитаны на одного отправителя и одного получателя. Сообщения содержат номер слота, идентификатор вызова и номер соединения. Завершение сбрасывает поколение соединения даже при полной очереди. Просроченные результаты отбрасываются. Пакеты до 1472 байт помещаются в сам элемент очереди. В каждой очереди WebRTC 256 мест, последние 16 зарезервированы для управления. В очередях LLM и политики по 64 места. Счётчики dropped доступны на соответствующих очередях в app.links.

Для записи SIP отдаёт заполненный буфер целиком. Готовые сегменты сохраняют исходный scope и id даже при повторном использовании порта. Уведомление ended ставится после последнего сегмента. При исчерпании мест запись сообщает об ошибке, пересылка аудио продолжается.

## Бизнес-логика

[policy.ts](src/workers/policy.ts) содержит типы входных данных и функцию decide. При сборке [компилятор политики](src/compile_policy.zig) запускается на хосте, использует [transplit](../../libs/transplit) для преобразования TypeScript в JavaScript и [zRun](../../libs/zRun) для выпуска policy.zbc. В целевом модуле исполняется байткод. Заменить его при инициализации можно через Options.policy_bytecode. Используйте только доверенные программы. На решение выделяется до 50 000 инструкций VM.

Сценарий получает тип события, scope, id, номера абонента и назначения, признаки доступности AI и транка. Для SIP сначала проверяется маршрут по источнику и вызываемому номеру. Для браузера scope берётся из сигнального IPC. Возможные результаты — ai, human, reject и ignore. Адрес транка остаётся в Zig. Перевод допускается только по событию transfer_to_human основной сессии провайдера.

## Профиль WebRTC

Одно соединение обслуживает один обмен offer/answer. При смене адреса или повторном согласовании нужно создать новое соединение. ICE restart и trickle ICE не поддерживаются. Шлюз принимает кандидаты UDP/IPv4 и передаёт аудио Opus без декодирования. Для OpenAI используется один упорядоченный надёжный канал `oai-events`. Сообщения браузера в обработчик событий провайдера не передаются.

## Подключение

Сборочный файл экспортирует `b.dependency("media_gateway", options).module("media-gateway")`. При включении в существующий Owner использовать один экземпляр модуля rutineset. Для freestanding задать в корневом модуле `std_options.logFn` платформенный логгер или `media.discardLog`. Стандартный логгер Zig может подтянуть хостовый ввод-вывод.

Пример инициализации для двух SIP-сторон в локальной сети. Адреса и номера иллюстративные. Переменные app, routes, bus, allocator и генератор случайных чисел должны жить до отключения набора. После init объект app перемещать нельзя.

```zig
const media = @import("media-gateway");
const Ip = @import("std").Io.net.IpAddress;
const routes = [_]media.Dialog.Route{.{
    .source = try Ip.parseIp4("10.0.0.10", 5060),
    .number = "100",
    .scope = "demo",
    .ai = false,
    .trunk = .{
        .address = try Ip.parseIp4("10.0.0.20", 5060),
        .uri = "sip:200@10.0.0.20:5060",
    },
}};
var app: media.Application(@TypeOf(bus.*)) = undefined;
try app.init(bus, .{
    .ip = .{10,0,0,5}, .mac = bus.local_mac,
    .next_hop = router_mac, .neighbors = neighbors,
}, .{
    .sip = 20, .webrtc = 21, .policy = 22, .llm = 23, .recording = 24,
    .network = 25, .timer = 26, .signaling = 27, .provider = 28,
}, .{
    .allocator = allocator, .random = csprng.random(),
    .ip = "10.0.0.5", .routes = &routes,
});
defer app.deinit();
var cpu: [5]media.Executor = undefined;
for (&cpu, [_]media.Role{ .sip, .webrtc, .policy, .llm, .recording }, 0..) |*owner, role, i| {
    try owner.init(&app, role, @intCast(20 + i));
}
```

На Revolution планировщик узла вызывает cpu[i].step(clock) на закреплённом за ролью реакторе. [Executor](src/workers/executor.zig) устанавливает в собственный Runtime набор из обработчика и локального таймера. Каждый проход передаёт блок времени через IPC и получает его обратно. Начальный ориентир для WebRTC и SIP — один проход в миллисекунду, включая периоды без пакетов. У всех CPU должны быть одинаковые шкалы монотонного времени и Unix. Само создание массива не запускает CPU. Экземпляры Executor и Application после init нельзя перемещать.

Для существующих Owner используйте app.setFor(role, id) и локальный endpoint timer в каждом Owner. Входящие команды направляйте на sip. Вариант app.set(id) устанавливает все пять рутин в один кооперативный Runtime. Для ручного последовательного режима доступен app.poll(clock, budget). Выберите один способ исполнения для каждой роли. Одновременный вызов poll и фоновых обработчиков нарушит владение очередями.

В режиме с многопоточным std.Io можно оставить SIP и сетевой драйвер в вызывающем потоке и запустить четыре остальных Owner через [Background](src/workers/background.zig). Следующий фрагмент заменяет создание массива cpu. Если нужен встроенный HTTPS, сначала передайте транспорт в initWith, как описано ниже.

```zig
var background: media.Background = undefined;
try background.start(io, &app);
defer background.stop();
while (running()) {
    // Драйвер обслуживает выделенный NetworkBus на этом же потоке.
    serviceNetwork(bus);
    app.step(.sip, media.Background.clock(io), 128);
    if (background.failure() != null) return error.MediaWorkerStopped;
}
```

Во всех многопоточных режимах требуется потокобезопасный аллокатор. Конфигурация, маршруты и ключевой материал живут до завершения работы. WebRTC и LLM инициализируют независимые CSPRNG до старта потоков. При остановке прекратите приём вызовов, завершите активные, дождитесь ended и заберите записи, остановите исполнителей, затем освободите app и пул.

SIP по умолчанию слушает 5060. Каждый слот занимает шесть UDP-портов с базы 20000. Смещения 0 и 1 предназначены для RTP абонента и оператора, 2 и 3 для WebRTC браузера и AI, 4 и 5 для независимой транскрипции сторон. По умолчанию доступно 16 слотов. Профиль SIP допускает Opus/48000/2 и пакеты по 20 мс. Входящий RTP ожидается с адреса и порта, указанных в SDP.

Для WebRTC передать `identity = try media.Identity.fromDer(der, scalar)`. DER — сертификат с публичным ключом P-256 размером до 1080 байт, scalar — 32 байта приватного ключа в big endian. Память сертификата остаётся у Owner. Для всех режимов нужен криптографически стойкий генератор с независимым начальным состоянием. Ключи в образ не включены.

## Ввод и вывод

Один вызов `app.take()` передаёт потребителю владение Notice. После обработки вызвать `notice.deinit()`. В очереди до 256 уведомлений. Для app.take() допускается один получатель. Счётчик потерь читается через app.dropped_notices.load(.monotonic). Поле link.dropped принадлежит потоку SIP.

| Уведомление | Действие интегратора |
|---|---|
| browser_answer | Вернуть браузеру SDP и идентификатор вызова |
| realtime_post | Передать multipart-запрос доверенному HTTPS-исполнителю вместе с id, scope и provider_id |
| event | Доставить JSON DataChannel обработчику транскрипции и команд |
| recording | Сохранить самостоятельный сегмент WebM по scope, id, direction и index |
| started, transferred, ended, failure | Обновить состояние звонка |

Для OpenAI Realtime рутина llm обслуживает пул TLS к api.openai.com и отправляет POST на /v1/realtime/calls. Аудио и события установленной сессии обслуживает webrtc. Пул предназначен для создания голосовых сессий. Текстовый WebSocket API Resonus здесь не реализован.

На хосте с многопоточным std.Io создайте пул до инициализации app и передайте его транспорт последним аргументом initWith.

```zig
var pool = try media.HostHTTPS.Pool.init(io, allocator, token, 4);
defer pool.deinit();
try app.initWith(bus, link, endpoints, config, .{ .transport = pool.transport() });
defer app.deinit();
```

[HostHTTPS.Pool](src/providers/https.zig) открывает соединения заранее, переиспользует их через HTTP keep-alive и выполняет запросы в отдельных заданиях std.Io. Токен заимствован на время жизни пула. На установку соединения отведено 10 секунд, на ответ 20 секунд. После сбоя соединение восстанавливается с задержкой от 250 мс до 8 секунд. Отправленный POST автоматически не повторяется.

Для freestanding задайте платформенную реализацию LlmTransport. Вызов begin с null начинает подключение, с запросом запускает обмен. Скопируйте тело и content_type до возврата из begin. Метод poll возвращает pending, connected или answer. Метод close отменяет операцию и освобождает слот. При отсутствии транспорта llm выдаёт realtime_post через app.take(). Доверенный внешний исполнитель возвращает SDP через provider_answer. Этот режим не открывает соединения самостоятельно.

Для SIP ↔ AI поставить ai=true. Если задан trunk, шлюз объявляет инструмент transfer_to_human и по событию модели набирает только настроенный адрес. При transcribe_human=true две дополнительные Realtime-сессии получают звук после подключения оператора. provider_id равен 0 для основной сессии, 1 для абонента и 2 для оператора. Дополнительные сессии по умолчанию отключены.

## IPC

Все многобайтные числа блока имеют порядок big endian. Поле text содержит u16 длины и затем указанное число байтов. Остаток блока передаётся без префикса. Источник команды проверяется по назначенным endpoint. Сигнализация должна получать scope из уже аутентифицированного контекста.

| Kind | Блок | Поля сообщения |
|---|---|---|
| tick | i64 монотонных миллисекунд, i64 микросекунд Unix | timer |
| udp | IPv4 источника, u16 порт источника, u16 локальный порт, датаграмма | network |
| call_offer, dictation_start | text scope, text инструкции, SDP | signaling |
| provider_answer | text scope, SDP | provider, connection_id, aux = provider_id |
| command | text scope, JSON | signaling, connection_id |
| dictation_stop, hangup | text scope | signaling, connection_id |

Ответ complete возвращает блок и request_id. Для нового вызова connection_id содержит идентификатор. Диктовка использует потоковую транскрипцию с ожиданием финальных событий до трёх секунд после остановки. Хранение сегментов и обработка событий выполняются за пределами шлюза. Команда complete подтверждает приём запроса. Решение zRun и согласование SDP приходят асинхронно через уведомления.

## Происхождение и лицензии

Код протоколов адаптирован под один модуль Zig. Сеть, время и генератор случайных чисел предоставляет вызывающая сторона. Для источников ниже зафиксированы ревизии до адаптации.

- [zigouat/media-protocols @ b6b7a7b16c](https://github.com/zigouat/media-protocols/tree/b6b7a7b16cdf13e9c5bd27adf86bec76282e930b) · [MIT](https://github.com/zigouat/media-protocols/blob/b6b7a7b16cdf13e9c5bd27adf86bec76282e930b/LICENSE) · ICE, STUN, TURN и SRTP
- [zigouat/sctp @ 884b83a3f3](https://github.com/zigouat/sctp/tree/884b83a3f31ce8f9576b1f6962827c6821c4e99c) · [MIT](https://github.com/zigouat/sctp/blob/884b83a3f31ce8f9576b1f6962827c6821c4e99c/LICENSE) · Ассоциация SCTP, фрагментация и повторная передача
- [zigouat/webrtc @ 1d9fb9a303](https://github.com/zigouat/webrtc/tree/1d9fb9a303e037e2597493cc4bfc69c8becc5593) · [MIT](https://github.com/zigouat/webrtc/blob/1d9fb9a303e037e2597493cc4bfc69c8becc5593/LICENSE) · Схема взаимодействия ICE, DTLS и канала данных
- [prothegee/zix @ 22b9d1c8e1](https://github.com/prothegee/zix/tree/22b9d1c8e16e8ca0364bb8b860f6f20ebeb1a3ed) · [BSD-3-Clause](https://github.com/prothegee/zix/blob/22b9d1c8e16e8ca0364bb8b860f6f20ebeb1a3ed/LICENSE) · Записи и фрагменты DTLS, PRF и экспорт ключей

Парсер SIP, Digest, обработка события перевода и WebM основаны на [Resonus](../../../business/integration/native/apps/resonus/src).

<details>
<summary>MIT · zigouat</summary>

```text
MIT License

Copyright (c) 2026 zig-streaming

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

</details>

<details>
<summary>BSD-3-Clause · Zix</summary>

```text
BSD 3-Clause License
(BSD-3-Clause; Expat)

Copyright (c) Prana Ron / prothegee

Redistribution and use in source and binary forms, with or without modification, are permitted provided that the following conditions are met:

1. Redistributions of source code must retain the above copyright notice, this list of conditions and the following disclaimer.

2. Redistributions in binary form must reproduce the above copyright notice, this list of conditions and the following disclaimer in the documentation and/or other materials provided with the distribution.

3. Neither the name of the copyright holder nor the names of its contributors may be used to endorse or promote products derived from this software without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS “AS IS” AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```

</details>
