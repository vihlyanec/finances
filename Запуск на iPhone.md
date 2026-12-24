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

Установка обновляет «Финансы» поверх прежней сборки Personal Team с тем же идентификатором. Не удаляй приложение с телефона. [Apple выдаёт профиль Personal Team на семь дней](https://developer.apple.com/help/account/basics/about-your-developer-account/).

Mac проверяет срок каждые 15 минут и при входе в систему. Если компьютер спал во время проверки, он выполнит её после пробуждения. За 48 часов до истечения профиля Mac начинает запрашивать новую подпись. После неудачной сборки повторяет запрос через час. Когда сборка готова, Mac проверяет доступность iPhone каждые 15 минут. Оставь Mac включённым с активным сеансом пользователя и доступом к интернету, а iPhone подключи по USB или держи в одной сети с Mac. После перезапуска разблокируй телефон.

При ошибке входа в Xcode Mac отправит уведомление. Если готовую сборку не удаётся установить из-за подключения, Mac напомнит об этом за сутки до истечения подписи или позже. Уведомление об одной и той же проблеме приходит не чаще раза в сутки, если macOS разрешает уведомления от «Редактора скриптов».

### Если подпись истекла

В **Xcode → Settings → Apple Accounts** проверь вход в прежнюю учётную запись Apple. Подключи iPhone и разблокируй его. Задание продолжит работу само. Для немедленной попытки и проверки результата выполни обе команды из папки проекта.

```sh
Scripts/refresh-iphone.sh --retry
Scripts/refresh-iphone.sh --status
```

Дата меняется только после подтверждения установки с iPhone. Если [Xcode использует прежний профиль из кэша](https://developer.apple.com/help/account/provisioning-profiles/edit-download-or-delete-profiles/), скрипт временно перемещает только точную копию проверенного профиля «Финансов» и повторяет сборку. Если Xcode не записал новый файл на место старого, скрипт возвращает прежний файл. Журналы проверки и установки находятся в `~/Library/Application Support/Finances/iPhoneRefresh/State`.

Чтобы обновить только фоновое задание и сохранить версию приложения, из которой оно делает сборку, выполни `/bin/bash Scripts/install-iphone-refresh.sh --update-agent`.

Если хочешь поставить новую версию из проекта после `git pull`, повтори команды `--install-now` и `install-iphone-refresh.sh TEAM_ID DEVICE_UDID` из начала раздела. Первая установит свежую сборку, вторая обновит копию проекта, из которой Mac продлевает подпись.

## Выпуск обновлений для пользователей iPhone

Для распространения через TestFlight и App Store нужен доступ к команде Apple Developer Program и App Store Connect. TestFlight доставляет обновления участникам тестирования, а каждая бета-сборка действует до 90 дней. После публикации в App Store последующие версии приходят через обычные обновления iOS. [TestFlight](https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview/) · [Обновления в App Store](https://support.apple.com/102629)

1. В команде Apple Developer Program зарегистрируй App ID `local.vihlyanec.finances` с возможностью iCloud и привяжи контейнер `iCloud.local.vihlyanec.finances`. Выбери эту команду в **FinancesiPhone → Signing & Capabilities**. Перед внешним тестированием или выпуском проверь CloudKit на тестовых данных и разверни схему контейнера в Production. [Развёртывание схемы](https://developer.apple.com/documentation/cloudkit/deploying-an-icloud-container-s-schema)
2. Создай запись приложения для этого App ID в App Store Connect. В Xcode выбери схему **FinancesiPhone**, устройство **Any iOS Device (arm64)** и выполни **Product → Archive**. В Organizer выбери **Distribute App** и загрузи сборку в App Store Connect. Для очередной загрузки увеличивай номер сборки (**Build**), а для новой версии в App Store также увеличивай **Version**. [Распространение из Xcode](https://developer.apple.com/documentation/xcode/distributing-your-app-for-beta-testing-and-releases) · [Новая версия в App Store Connect](https://developer.apple.com/help/app-store-connect/update-your-app/create-a-new-version)
3. Если сборка помечена **Missing Compliance**, ответь на вопросы App Store Connect об использовании шифрования. Для тестирования добавь обработанную сборку в группу TestFlight. Для выпуска заполни карточку приложения, включая ссылку на политику конфиденциальности и сведения об обработке данных, затем отправь версию на проверку Apple. [Шифрование в TestFlight](https://developer.apple.com/help/app-store-connect/test-a-beta-version/provide-export-compliance-information-for-beta-builds/) · [Конфиденциальность в App Store Connect](https://developer.apple.com/help/app-store-connect/manage-app-information/manage-app-privacy)

### Переход с Personal Team

У сборки из скрипта Personal Team отдельный идентификатор `local.vihlyanec.finances.dev`, поэтому версия из TestFlight или App Store установится отдельно. Перед переходом синхронизируй финансовую книгу в старом приложении через папку iCloud Drive. В новой версии выбери ту же папку и проверь операции и остатки. Вход в ChatGPT и локальные настройки потребуется настроить заново.

## Как работает версия для iPhone

- Основные разделы находятся в нижней панели. Цели, долги, категории, аналитика, ИИ‑помощник и настройки доступны в **Ещё**.
- Кнопка **+** в разделе **План** создаёт план для выбранного месяца. В других разделах она открывает новую операцию. Сумму можно сохранить с открытой клавиатурой.
- Нажми на название или сумму операции, чтобы отредактировать её. Кнопка **…** в строке показывает подробности и действия. У счёта в этом меню есть **Сверить остаток**.
- В разделе **Счета** нажми **Остатки по счетам**, чтобы развернуть сводку. В настройках рядом с заголовком можно выбрать счета и собрать их в группы.
- Быстрый ввод открывается кнопкой с молнией. Ссылка `finances://quick-entry` открывает тот же экран из приложения «Команды».
- Синхронизация запускается при открытии и сохранении записей, а также во время работы приложения на экране. В настройках есть кнопка **Синхронизировать сейчас**. Данные сохраняются на устройстве для работы офлайн.
- При первом подключении ИИ‑помощника на новом устройстве войди в ChatGPT.

[Настройка iCloud Drive](https://support.apple.com/en-us/118443) · [Запуск на устройстве](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices) · [Условия бесплатной подписи](https://developer.apple.com/help/account/basics/about-your-developer-account/)
