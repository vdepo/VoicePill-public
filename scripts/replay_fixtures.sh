#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p .cache/perf/fixtures
cd .cache/perf/fixtures
fixture() {
  test ! -f "$1.wav" || return 0
  say -v Milena -o "$1.aiff" "$2"
  afconvert -f WAVE -d LEF32@16000 -c 1 "$1.aiff" "$1.wav"
}
fixture A 'Запиши мою задачу'
fixture B 'Открой новый проект в браузере Google Chrome'
fixture C 'Сегодня утром мы отправились гулять по парку и увидели белку на ветке. [[slnc 950]] Поздно вечером мы вернулись домой и приготовили ужин.'
fixture C2 'Сегодня утром мы отправились гулять по парку и увидели белку на ветке высокого дерева рядом с большим каменным домом где живут наши друзья'
shasum -a 256 *.wav
