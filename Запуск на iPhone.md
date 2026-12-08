# Финансы на iPhone и Mac

Открой `Finances.xcodeproj` в Xcode с iOS SDK 26 или новее. Используй схему `FinancesiPhone` для iPhone и `FinancesMac` для Mac. Обе собираются с общим финансовым ядром `FinanceCore`.

## Синхронизация через iCloud Drive

1. На обоих устройствах включи iCloud Drive с одним Apple Account.
2. На Mac открой **На этом Mac → Синхронизация iCloud Drive → Выбрать папку**. Создай отдельную папку **Финансы** в iCloud Drive и выбери её. Приложение использует твою текущую книгу из `~/Library/Application Support/Finances/ledger.json`.
3. На iPhone открой **Ещё → Синхронизация iCloud Drive → Выбрать папку** и укажи ту же папку из iCloud Drive. Дай iCloud время загрузить книгу и при необходимости нажми **Синхронизировать сейчас**.

Подключай сначала устройство с существующей книгой. Если на двух устройствах уже заведены разные книги или одна запись изменена одновременно, приложение приостанавливает объединение и показывает причину. Папка синхронизирует финансовую книгу. Настройки входа в ChatGPT и переписка хранятся на устройстве.

## Установка и обновление подписи Personal Team

Установи Xcode, войди в свою учётную запись в **Xcode → Settings → Apple Accounts** и сопряги iPhone с Mac. На телефоне нужен режим разработчика. В командах ниже укажи идентификатор Personal Team и UDID этого iPhone.

```sh
/bin/bash Scripts/refresh-iphone.sh --install-now TEAM_ID DEVICE_UDID "$HOME/Library/Application Support/Finances/iPhoneRefresh/State"
/bin/bash Scripts/install-iphone-refresh.sh TEAM_ID DEVICE_UDID
```

Установка обновляет «Финансы» поверх предыдущей сборки Personal Team с тем же идентификатором приложения. Задание Mac проверяет срок подписи каждые 15 минут и пробует обновить её за 48 часов до истечения. Для установки Mac должен быть включён, а iPhone доступен Xcode по USB или по сети. После перезапуска iPhone нужно хотя бы раз разблокировать. Если Xcode запрашивает разблокировку или возвращает прежний профиль, задание повторяет попытку позже. Apple выдаёт профиль Personal Team на семь дней.

Состояние и дата последней подтверждённой подписи находятся в `~/Library/Application Support/Finances/iPhoneRefresh/State`.

После обновления исходников через `git pull` повтори обе команды. Первая установит свежую сборку, вторая обновит копию проекта, из которой Mac продлевает подпись.

## Выпуск обновлений для пользователей iPhone

Для распространения через TestFlight и App Store нужен доступ к команде Apple Developer Program и App Store Connect. TestFlight доставляет обновления участникам тестирования, а каждая бета-сборка действует до 90 дней. После публикации в App Store последующие версии приходят через обычные обновления iOS. [TestFlight](https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview/) · [Обновления в App Store](https://support.apple.com/102629)

1. В команде Apple Developer Program зарегистрируй App ID `local.vihlyanec.finances` с возможностью iCloud и привяжи контейнер `iCloud.local.vihlyanec.finances`. Выбери эту команду в **FinancesiPhone → Signing & Capabilities**. Перед внешним тестированием или выпуском проверь CloudKit на тестовых данных и разверни схему контейнера в Production. [Развёртывание схемы](https://developer.apple.com/documentation/cloudkit/deploying-an-icloud-container-s-schema)
2. Создай запись приложения для этого App ID в App Store Connect. В Xcode выбери схему **FinancesiPhone**, устройство **Any iOS Device (arm64)** и выполни **Product → Archive**. В Organizer выбери **Distribute App** и загрузи сборку в App Store Connect. Для очередной загрузки увеличивай номер сборки (**Build**), а для новой версии в App Store также увеличивай **Version**. [Распространение из Xcode](https://developer.apple.com/documentation/xcode/distributing-your-app-for-beta-testing-and-releases) · [Новая версия в App Store Connect](https://developer.apple.com/help/app-store-connect/update-your-app/create-a-new-version)
3. Если сборка помечена **Missing Compliance**, ответь на вопросы App Store Connect об использовании шифрования. Для тестирования добавь обработанную сборку в группу TestFlight. Для выпуска заполни карточку приложения, включая ссылку на политику конфиденциальности и сведения об обработке данных, затем отправь версию на проверку Apple. [Шифрование в TestFlight](https://developer.apple.com/help/app-store-connect/test-a-beta-version/provide-export-compliance-information-for-beta-builds/) · [Конфиденциальность в App Store Connect](https://developer.apple.com/help/app-store-connect/manage-app-information/manage-app-privacy)

### Переход с Personal Team

У сборки из скрипта Personal Team отдельный идентификатор `local.vihlyanec.finances.dev`, поэтому версия из TestFlight или App Store установится отдельно. Перед переходом синхронизируй финансовую книгу в старом приложении через папку iCloud Drive. В новой версии выбери ту же папку и проверь операции и остатки. Вход в ChatGPT и локальные настройки потребуется настроить заново.

## Как работает версия для iPhone

- Основные разделы находятся в нижней панели. Цели, долги, категории, аналитика, ИИ‑помощник и настройки доступны в **Ещё**.
- Быстрый ввод открывается кнопкой с молнией. Ссылка `finances://quick-entry` открывает тот же экран из приложения «Команды».
- Синхронизация запускается при открытии и сохранении записей, а также во время работы приложения на экране. В настройках есть кнопка **Синхронизировать сейчас**. Данные сохраняются на устройстве для работы офлайн.
- При первом подключении ИИ‑помощника на новом устройстве войди в ChatGPT.

[Настройка iCloud Drive](https://support.apple.com/en-us/118443) · [Запуск на устройстве](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices) · [Условия бесплатной подписи](https://developer.apple.com/help/account/basics/about-your-developer-account/)
