Organic запускает команды Script Z через встроенную среду zRun. Команда `content` читает описание сборки и вызывает нативные модули через общий интерфейс Connector.

## Разбор файла

Запустите из корня infrastructure после сборки Organic.

```sh
tools/organic/out/organic content ast README.md
```

Адаптер `markdown.ast` возвращает JSON с узлами документа, заголовками и метаданными.

## Импорт коллекции

```sh
cd demos/local/docs
mkdir -p out
../../../tools/organic/out/organic content import collection.json
```

Адаптер `blocks.putJson` сжимает JSON и записывает блок под его хешем. Поле `store` в конфигурации включает дополнительную запись в файл Buddy.
