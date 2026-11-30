# Утечка в apulse и исправленный `libpulse.so.0`

## Что было

Soloist выводит звук через PulseAudio API, а на колонке PulseAudio нет: его
заменяет [apulse](https://github.com/i-rinat/apulse) (MIT) из рантайма
совместимости [spotiya](https://github.com/klockky/spotiya) v0.10.1 —
`/data/opt/solo/lib/libpulse.so.0`.

На каждую операцию (`pa_stream_write`, запрос задержки, cork…) apulse ставит
одноразовое событие: `pa_operation_launch` → `api->defer_new(...)`. Цикл
`pa_mainloop_dispatch` достаёт событие из очереди и вызывает колбэк, но
`defer_free` не вызывает никто — 16 байт GSlice остаются навсегда. Во время игры
Soloist делает ~300 операций в секунду: RSS растёт на ~20 МБ в час. Через 6–8 часов
у колонки (≈490 МБ RAM без swap, часть занята `/tmp` в памяти) кончается память,
система начинает перечитывать код с флеша: нагрузка 10+, голос отвечает с
задержкой, сторож перезапускает Soloist или колонка перезагружается.

## Исправление

`src/apulse-defer-free.patch` — одна строка `api->defer_free(de);` в начале четырёх
одноразовых колбэков (`apulse-context.c`, `apulse-operation.c`, два в
`apulse-stream.c`). Событие к этому моменту уже вынуто из очереди, освобождать его
больше некому.

Проверено на колонке: созданных событий ровно столько же, сколько освобождённых;
за 9 часов игры RSS Soloist 47 → 52 МБ (было +20 МБ в час), свободная память
не убывает.

## Как попадает на колонку

В пакете — готовый `bin/libpulse.so.0`, собранный по рецепту spotiya с этим
патчем. Установщик кладёт его в `/data/opt/solo/lib/` поверх файла из рантайма —
и при первой установке, и при обновлении (старый файл сохраняется в `backups/`).
`--update-soloist` заново скачивает рантайм, но исправленный файл ставится
следом.

## Собрать самому

Рецепт — `soloist/build-apulse.sh` из spotiya (тот же коммит apulse `5d654ce`,
те же патчи и пакеты glibc 2.38 / glib 2.62 из `soloist/sources.json`, сверка
SHA-256) плюс этот патч сразу после `apulse-spotiya.patch`:

```bash
patch --directory="$src" -p1 --forward --force < apulse-defer-free.patch
```

Компилятор — arm-linux-gnueabihf gcc (spotiya берёт Linaro 6.5). Готовый файл
передайте сборке пакета:

```bash
LIBPULSE=/path/to/libpulse.so.0 ZIG=/path/to/zig ./build.sh pack
```

Без `LIBPULSE` пакет собирается без него, и установщик оставляет файл рантайма
(с утечкой).
