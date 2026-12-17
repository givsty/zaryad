# Заряд для Windows x64

Используются C, Win32, GDI, SetupAPI и HID. Нужен Zig 0.13.0 и системные библиотеки Windows, перечисленные в `build.sh`. В каталоге Windows выполните `ZIG=zig sh build.sh` из оболочки с доступным zig.

Переносимые тесты протоколов, разбора ответов приёмников и правил уведомлений:

```sh
zig cc -std=gnu11 -Wall -Wextra tests.c -o tests
./tests
```

В некоторых ограниченных средах Windows встроенный в Zig компилятор ресурсов `rc.exe` не запускается. Тогда соберите программу без `icon.rc` и добавьте значок в готовый PE отдельным проходом:

```sh
zig cc -target x86_64-windows-gnu -O2 -s -municode -Wl,--subsystem,windows -DUNICODE -D_UNICODE main.c -o Zaryad.exe -lbthprops -lsetupapi -lhid -lshell32 -lgdi32 -luser32 -ladvapi32
python embed_icon.py Zaryad.exe battery.ico
```

`embed_icon.py` использует только стандартную библиотеку Python и Win32 API: он добавляет RT_ICON и RT_GROUP_ICON с идентификатором 1, который загружает трей. Файл `font.h` содержит таблицу из Pixel.swift, значок создан из того же рисунка. Программа использует только системные библиотеки Windows. Сборка без сертификата.

Обнаружение и ручной опрос проверены на реальном ПК с Windows x64: Logitech G435 (`046D:0ACB`), ARDOR GAMING Edge Air Ultra (`25A7:FA7C`) и Attack Shark X85 на SONiX-донгле `0C45:FEFE` (процент батареи по команде `20 01` на `FF60`, без признака зарядки). Для G435 (`046D:0ADF`) и ARDOR Rukh (`3554:F53E`) используются совместимые пути кода, но таких физических экземпляров в тесте не было. Идентификатор `0C45:FEFE` также встречается в других клавиатурах SONiX; название Attack Shark X85 для него подтверждено владельцем тестового ПК.
