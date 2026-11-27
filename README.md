# Авто Лаунчер — обновления

Здесь лежат только готовые сборки лаунчера для магнитолы:

- `AutoLauncher.apk` — последняя версия;
- `version.json` — номер версии и контрольная сумма (по ней лаунчер проверяет файл перед установкой).

Лаунчер сам проверяет этот репозиторий: «Лаунчер» → «Обновление».
Скачать вручную: [AutoLauncher.apk](https://github.com/Myrzikbog/autolauncher-apk/raw/main/AutoLauncher.apk)

## Сервер диагностики (по желанию)

`server/` — маленький приёмник диагностики для своего сервера (Google Cloud e2-micro и т.п.).
Установка в окне SSH сервера:

```
curl -fsSL https://raw.githubusercontent.com/Myrzikbog/autolauncher-apk/main/server/setup.sh | sudo bash
```
