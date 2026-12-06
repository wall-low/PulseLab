# PulseLab – спортивная аналитическая платформа (Лыжи / Ski Pro + Плавание + AI)

Нативная платформа на Swift 6 / SwiftUI / SQLite для **Apple Watch**, **iPhone** и **Mac** в едином Xcode-проекте **`PulseLab.xcodeproj`**.

## Как открыть и запустить

Открой проект в Xcode:

```bash
open /Users/danilavalov/Training/PulseLab.xcodeproj
```

В проекте настроены 3 схемы:

1. **`PulseLabDesktop` (Mac)** – выбери `My Mac` и нажми Run (`⌘R`). При первом запуске загрузятся 30-дневные демо-данные по лыжам и плаванию.
2. **`PulseLabMobile` (iPhone + Apple Watch)** – выбери свой iPhone, в **Signing & Capabilities** (у таргетов `PulseLabMobile` и `PulseLabWatch`) укажи свой бесплатный **Personal Team** и поменяй Bundle ID на уникальный (например `com.твоеимя.pulselab` и `com.твоеимя.pulselab.watchkitapp`), затем нажми Run (`⌘R`).
3. **`PulseLabWatch` (Apple Watch – Ski Pro)** – устанавливается вместе с `PulseLabMobile` или запускается отдельно на часах.

## Возможности Ski Pro на Apple Watch

- Запуск тренировки **Лыжи – Конёк (Pro)** и **Лыжи – Классика** прямо с часов (сохраняет полноценную тренировку и GPS-трек в Apple Health).
- 3 экрана во время катания:
  - **Управление**: Пауза / Старт, Круг (Lap), Завершить.
  - **Главный HUD**: текущая и средняя скорость (км/ч), дистанция, время, пульс и цветовая пульсовая зона (Z1–Z5).
  - **Рельеф и техника**: набор высоты (м), текущий уклон (%), Live SEI и экспериментальный ритм отталкиваний (акселерометр `CMBatchedSensorManager`).
- После финиша метаданные снега и сводка ритма автоматически улетают на iPhone по `WatchConnectivity`.

## Синхронизация iPhone ↔ Mac (без CloudKit)

Открой PulseLab одновременно на iPhone и Mac – устройства найдут друг друга автоматически через `Network.framework` + Bonjour с `includePeerToPeer = true` (поиск по Bluetooth, передача по Wi-Fi или напрямую как AirDrop). Перейди в **Синхр. / Настройки** и нажми **Отправить данные**.

## Подключение к AI-подпискам (MCP)

Собери локальный read-only MCP-сервер:

```bash
cd /Users/danilavalov/Training/PulseLabCore && swift build --product pulselab-mcp
```

Готовый JSON-конфиг для Claude Desktop / Antigravity / Cursor или отчёт в 1 клик для любого AI-чата доступен в разделе **AI-аналитика** на Mac.
