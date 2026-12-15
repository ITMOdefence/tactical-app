# tactical-app

Приложение на Gon-On для совместной карты: группы, участники и точки, рассчитанные по фотографии и положению устройства.

Сейчас реализован **сервер**. Каталог `client/` предназначен для будущего пользовательского приложения; готового клиентского интерфейса в этой ветке нет.

## Структура

| Каталог | Содержимое |
| --- | --- |
| [`server/`](server/README.md) | Сервер на Gon-On, запуск и тесты |
| [`client/`](client/README.md) | Место для будущего клиента |
| [`server/docs/ARCHITECTURE.md`](server/docs/ARCHITECTURE.md) | Архитектура и форматы обмена GM1 |
| [`docs/VERIFICATION.md`](docs/VERIFICATION.md) | Проверенные версии и результаты тестирования |

Сервер принимает TCP-соединения, проверяет клиентов, создаёт группы и приглашения, сохраняет точки в DeathBoobs и рассылает изменения участникам. Протокол **GM1 поверх TCP**; NetBro/WebSocket в этот маршрут не включён.

## Согласованные компоненты

| Компонент | Версия |
| --- | --- |
| Gon-On | [`feature/tactical-backend`](https://github.com/ITMOdefence/Gon-On/tree/feature/tactical-backend), ALBC 3.4 |
| GVM | [`feature/tactical-backend`](https://github.com/ITMOdefence/GVM/tree/feature/tactical-backend), ALBC 3.4 |
| DeathBoobs | [`8340dfc59f484d1fe02b893cb98cda368451718f`](https://github.com/ITMOdefence/DeathBoobs/tree/8340dfc59f484d1fe02b893cb98cda368451718f) |
| PUNos для сборки GVM | [`00b594e1e44fc56bf24da0a01cddf101d34255c8`](https://github.com/ITMOdefence/PUNos/tree/00b594e1e44fc56bf24da0a01cddf101d34255c8) |

Сервер зависит от служебных функций языка и ВМ в указанных ветках. Основные ветки Gon-On/GVM на момент подготовки не поддерживают эти вызовы.

## Начало работы

1. Собрать компилятор из указанной ветки Gon-On: `./gradlew test installDist`.
2. Собрать GVM в Linux x86_64 с закреплёнными PUNos и DeathBoobs: `make all check`.
3. Перейти в `server/`, создать `build/` и скомпилировать `server.al` через `APPLANGC` — путь к `Gon-On/build/install/applang/bin/applang`.
4. Подготовить конфигурацию сервера и постоянный ext4-каталог по [инструкции](server/README.md).
5. Запустить сервер через `server/run.py` и подключить клиент по протоколу GM1.

Внешний доступ к TCP-порту и защищённый маршрут настраиваются при развёртывании. Камера, обработчик CVless, геопозиционирование и рисование карты относятся к клиентской части.

Код приложения и изменения компонентов опубликованы в отдельных feature-ветках. Слияние в `main` не выполнялось.
