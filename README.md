# Trobsidian

Trobsidian открывает Markdown внутри одного рабочего пространства TrorPad.
Слева дерево заметок, в центре чтение. Открытие заметки не меняет проект
и не создаёт ещё одну вкладку редактора.

## Установочная сборка для Windows: 0.9.0-dev.8

[Скачать архив из проверенного прогона GitHub Actions](https://github.com/RebelGun222/Trobsidian/actions/runs/48089329010/artifacts/16181818062).
В архиве GitHub находится `Trobsidian for windows 0.9.0-dev.8.zip`.

1. Распакуйте этот ZIP в отдельную папку и запустите `Trobsidian for windows.exe`.
2. В «Плагины → Управление плагинами → Установить из ZIP» выберите
   `Trobsidian plugin.zip`, не распаковывая его.
3. Откройте «Плагины → Trobsidian», выберите папку хранилища и нажмите на
   Markdown-файл в дереве. Открывать папку как проект TrorPad и печатать путь не нужно.

Обычный TrorPad заменять не нужно. Доступ к отдельному хранилищу только для
чтения. «Назад» и «Вперёд» восстанавливают позицию в заметке. Редактирования
и Live Preview в dev.8 нет; оглавление пока проверяется в экспериментальной
ветке и не входит в этот архив.

## Разработка

- [Последовательная инструкция](docs/trobsidian-workspace-plan.md)
- [Эталон и сценарии этапа 0](docs/workspace-reference.md)
- [История первого прототипа](docs/workspace-stage-1.md)
- [Оглавление: этапы и проверки](experiments/outline/README.md)

```sh
bash build.sh
node --test tests/reference/fixture.test.mjs tests/workspace/isolated.test.mjs experiments/outline/anchor-requests.test.mjs
```
