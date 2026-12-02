# Авто Лаунчер — обновления

Здесь лежат только готовые сборки лаунчера для магнитолы:

- `AutoLauncher.apk` — последняя версия;
- `PhoneCompanion.apk` — приложение для Android-телефона: уведомления с телефона на экране магнитолы;
- `version.json` — номер версии и контрольная сумма (по ней лаунчер проверяет файл перед установкой).

Лаунчер сам проверяет этот репозиторий: «Лаунчер» → «Обновление».
Скачать вручную: [AutoLauncher.apk](https://github.com/Myrzikbog/autolauncher-apk/raw/main/AutoLauncher.apk) ·
[PhoneCompanion.apk](https://github.com/Myrzikbog/autolauncher-apk/raw/main/PhoneCompanion.apk)

## Сервер диагностики (по желанию)

`server/` — маленький приёмник диагностики для своего сервера (Oracle, Google Cloud и т.п.).
Если на сервере уже есть сайт на 80/443, скрипт его не трогает и подскажет, что добавить для `/autolauncher/`.
Установка в окне SSH сервера:

```
curl -fsSL https://raw.githubusercontent.com/Myrzikbog/autolauncher-apk/main/server/setup.sh | sudo bash
```
