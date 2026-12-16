# Запуск проекта на Mac Mini (для Олега)

Один раз:

1. Распакуй архив в папку проектов, например `~/Projects/Dexterity`.
2. Поставь инструменты: `brew install xcodegen gh` и Gemini CLI: `npm install -g @google/gemini-cli`.
3. Узнай свой Team ID (developer.apple.com → Membership) и добавь в `~/.zshrc`:
   `export DEXTERITY_TEAM_ID=XXXXXXXXXX`
4. Создай репозиторий и выложи код:
   ```bash
   cd ~/Projects/Dexterity
   git init -b main && git add . && git commit -m "Initial skeleton"
   gh repo create dexterity --public --source . --push
   ```
5. Для релизов (позже, перед первой бетой) сохрани данные нотаризации в связке ключей:
   `xcrun notarytool store-credentials dexterity-notary --apple-id <твой Apple ID> --team-id $DEXTERITY_TEAM_ID`
6. Настрой SSH-доступ к MacBook Air под именем `air` (в `~/.ssh/config`), чтобы Fable мог собирать
   чужие pull request на нём.

Запуск работы:

1. Открой папку в Claude Code и выбери модель Claude Fable.
2. Первым сообщением вставь текст из `docs/agents/ORCHESTRATOR.md` (всё, что ниже линии `---`).
3. Fable сам: соберёт проект, починит ошибки компиляции, заведёт метки, этапы и задачи на GitHub
   и пришлёт тебе отчёт на русском.
4. В следующих сессиях достаточно написать: «Продолжай как оркестратор по docs/agents/ORCHESTRATOR.md».

Что останется на тебе: проверки на реальном трекпаде (Fable пришлёт точный список), запись жестов для
тестов (кнопка «Record touches» в меню) и выпуск стабильных версий (`./scripts/release.sh stable`).
