// Этот файл добавляется в конец App.swift только для тестовой сборки.
extension App {
    private func runUITest() {
        defaults.removePersistentDomain(forName:"local.zaryad.uitest")
        state = PanelState()
        func find(_ name:String,_ view:NSView) -> NSButton? {
            if let b = view as? NSButton,b.accessibilityLabel()?.hasPrefix(name) == true { return b }
            for v in view.subviews { if let b = find(name,v) { return b } }
            return nil
        }
        func ensure(_ ok:Bool,_ what:String) {
            print(ok ? "OK" : "FAIL",what)
            fflush(stdout)
            if !ok { exit(1) }
        }
        func press(_ name:String) {
            let b = find(name,surface)
            ensure(b != nil,"Кнопка «"+name+"»")
            b?.performClick(nil)
        }
        func inspect(_ count:Int) {
            if busy && count > 0 { DispatchQueue.main.asyncAfter(deadline:.now()+0.2) { inspect(count-1) }; return }
            ensure(!busy && state.updated != nil,"Поиск завершён, устройств: \(state.snapshot.devices.count)")
            let height = surface.bounds.height
            if !state.snapshot.devices.isEmpty {
                let b = surface.subviews.compactMap { $0 as? NSScrollView }.first?.documentView?.subviews.first as? NSButton
                b?.performClick(nil)
                ensure(!state.expanded.isEmpty && surface.bounds.height > height,"Строка раскрылась")
                ensure(panel.frame.size == surface.frame.size,"Размер панели совпадает с содержимым")
                if let first = state.snapshot.devices.first, first.showsEarbuds {
                    let visible = surface.subviews.compactMap { $0 as? NSScrollView }.first?.documentView?.subviews ?? []
                    let label = (visible.first as? NSButton)?.accessibilityLabel() ?? ""
                    ensure(["Левый наушник","Правый наушник","Футляр"].allSatisfy{ label.contains($0) },
                           "Все три части видны в раскрытой строке")
                    ensure(visible.count == state.snapshot.devices.count,"Строка для каждого устройства")
                    (visible.first as? NSButton)?.performClick(nil)
                    ensure(state.expanded.isEmpty && surface.bounds.height == height,"Шторка свернулась")
                }
            }
            press("Настройки")
            ensure(state.settings && !state.notifications,"Уведомления выключены по умолчанию")
            press("Увеличить порог")
            ensure(state.threshold == 21 && defaults.integer(forKey:"threshold") == 21,"Порог сохранён")
            press("Уменьшить порог")
            ensure(state.threshold == 20,"Порог уменьшен")
            press("Только данные macOS")
            ensure(state.passive && defaults.bool(forKey:"passive"),"Пассивный режим включён")
            press("К устройствам")
            ensure(!state.settings,"Возврат к списку")
            press("Скрыть панель")
            ensure(!panel.isVisible,"Панель скрыта")
            item.button?.performClick(nil)
            ensure(panel.isVisible,"Повторное открытие из строки меню")
            defaults.removePersistentDomain(forName:"local.zaryad.uitest")
            quit()
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+0.6) {
            ensure(self.panel.isVisible && self.item.button?.image != nil,"Первый запуск и значок")
            ensure(self.panel.frame.size == self.surface.frame.size,"Размер панели")
            press("Обнаружить")
            inspect(100)
        }
    }
}
