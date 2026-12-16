import Foundation

private final class Fake: ReportChannel {
    var output: [([UInt8],Int,Bool)] = []
    var input = [[[UInt8]]]()
    var feature = [[UInt8]]()
    var failAt: Int?
    func send(_ bytes:[UInt8],id:Int,feature:Bool) -> Bool {
        output.append((bytes,id,feature))
        return output.count != failAt
    }
    func receive(_ seconds:TimeInterval,until:(([UInt8])->Bool)?) -> [[UInt8]] {
        if input.isEmpty { return [] }
        return input.removeFirst()
    }
    func readFeature6() -> [UInt8]? {
        if feature.isEmpty { return nil }
        return feature.removeFirst()
    }
}

@main struct Checks {
    static var count = 0
    static func check(_ condition:Bool,_ what:String) {
        count += 1
        if !condition { print("Ошибка проверки",count,what); exit(1) }
    }
    static func main() throws {
        for value in ["64 %","64 %","64%","64"] { check(percent(value) == 64,"Проценты") }
        for value:Any in ["10 мВ", "-1","42.8%",101,255,"",true,NSNull()] {
            check(percent(value) == nil,"Отказ от некорректного значения")
        }
        check(percent(0) == 0 && percent(100) == 100,"Границы")
        let root = """
        {"SPBluetoothDataType":[{"controller_properties":{"controller_state":"attrib_on"},
          "device_connected":[{"Тест":{"device_minorType":"Headphones","device_batteryLevelRight":"64 %",
            "device_address":"AB-CD-EF-12-34-56"}},{"Клавиатура":{"device_batteryLevelMain":"0 %"}},
            {"Мышь":{"device_minorType":"Mouse"}}],
          "device_not_connected":[{"Лишний":{"device_batteryLevelMain":"91 %"}}]}]}
        """
        var s = MacReports.bluetooth(Data(root.utf8))
        check(s.devices.count == 3 && s.state == .on,"Фильтр подключений")
        check(s.devices[1].primary?.value == 0 && s.devices[1].kind == .keyboard,"Нулевой заряд")
        check(s.devices[2].primary == nil && s.devices[2].kind == .mouse,"Отсутствующий заряд")
        check(s.devices[0].primary?.value == 64 && s.devices[0].id == "abcdef123456","Нормализация адреса")
        check(MacReports.bluetooth(nil).state == .unavailable,"Недоступный отчёт")
        check(MacReports.bluetooth(Data(root.replacingOccurrences(of:"attrib_on",with:"attrib_off").utf8)).devices.isEmpty,"Bluetooth выключен")
        var data = Data()
        let rows:[Fields] = [
            ["Name":"Mac","Type":"InternalBattery","Current Capacity":99],
            ["Name":"Тест","Transport Type":"USB","Current Capacity":77],
            ["Name":"Тест","Part Identifier":"Left","Group Identifier":"aux","Current Capacity":74,"Is Charging":true],
            ["Name":"Тест","Part Identifier":"Right","Current Capacity":61],
            ["Name":"Футляр","Group Identifier":"aux","Part Identifier":"Case","Current Capacity":12],
            ["Name":"Тест","Part Identifier":"Right","Is Present":false,"Current Capacity":9],
            ["Name":"Постороннее устройство","Current Capacity":68]]
        for fields in rows {
            var row: Fields = ["Transport Type":"Bluetooth LE","Type":"Accessory Source"]
            row.merge(fields) { _,new in new }
            data += try PropertyListSerialization.data(fromPropertyList:row,format:.xml,options:0)
        }
        let sources = MacReports.powerSources(data)
        check(sources.count == 4,"Фильтр аксессуаров")
        MacReports.supplement(&s,power:sources)
        let d = s.devices[0]
        check(s.devices.count == 3 && d.levels[.left] == Level(value:74,charging:true),"Совмещение источников")
        check(d.primary?.value == 61 && d.levels[.box]?.value == 12,"Заряд наушников отдельно от футляра")
        check(!Hardware.looksWireless(0x3554f53d,"Wireless Mouse",flag:false),"Отключение проводного режима")
        check(!Hardware.looksWireless(0x11111234,"USB Keyboard",flag:false),"Проводная клавиатура")
        check(Hardware.looksWireless(0x046d0acb,"",flag:false),"G435")
        check(Hardware.looksWireless(0x3554f53e,"",flag:false),"Rukh")
        check(Hardware.looksWireless(0x25a7fa7c,"",flag:false),"Edge Air Ultra")
        check(Hardware.looksWireless(0x11112222,"2.4G Receiver",flag:false),"Радиоприёмник")
        let r = Hardware.Receiver(id:"acb",code:G435.classic,name:"")
        let without = Hardware.probe(r,manual:true,classic:false)
        check(without[0].primary == nil && without[0].isClassic,"Старый приёмник по умолчанию не опрашивается")

        // Bluetooth Classic supplies one bud and LE supplies the other bud and case.
        let title = "AirPods Pro"
        let primary:Fields = [title:["device_address":"10:10:10:10:10:10", "device_minorType":"Headphones",
            "device_serialNumber":"pair-a", "device_serialNumberLeft":"left-a", "device_batteryLevelRight":"82 %"]]
        let secondary:Fields = [title:["device_address":"22:22:22:22:22:22",
            "device_batteryLevelLeft":"96 %","device_batteryLevelCase":"31 %"]]
        let separate:Fields = [title:["device_address":"33:33:33:33:33:33", "device_minorType":"Headphones",
            "device_serialNumber":"pair-b","device_batteryLevelLeft":"75 %"]]
        let mouseRow:Fields = ["Мышь":["device_minorType":"Mouse","device_batteryLevelMain":"41 %"]]
        func reported(_ entries:[Fields]) throws -> Snapshot {
            let body = try JSONSerialization.data(withJSONObject:["SPBluetoothDataType":[["device_connected":entries]]])
            return MacReports.bluetooth(body)
        }
        let joined = try reported([primary,secondary,mouseRow])
        let reversed = try reported([secondary,primary,mouseRow])
        check(joined.devices.count == 2 && joined.devices.last?.kind == .mouse,"Пара и мышь остаются двумя строками")
        let pair = joined.devices[0]
        check(pair.parts == [.left,.right,.box] && pair.primary?.value == 82,"Все части в одной паре")
        check(pair.id == "101010101010" && reversed.devices.first?.id == pair.id,"Порядок обнаружения не сбрасывает шторку")
        check(reversed.devices.first?.levels == pair.levels,"Порядок не влияет на показания")
        check(joined.match("",id:"222222222222") == 0,"Второй адрес принадлежит той же паре")
        check(pair.details.map{$0.0} == ["Левый наушник","Правый наушник","Футляр"],"Порядок строк шторки")
        let one = try reported([primary]).devices[0]
        check(one.details.map{$0.1} == ["Нет данных","82%","Нет данных"],"Строки остаются при неполном отчёте")
        let separatePairs = try reported([primary,separate])
        check(separatePairs.devices.count == 2 && separatePairs.match(title) == nil,"Две разные пары с одним именем")
        let maxima = Device(id:"overear",name:"AirPods Max",kind:.headphones,levels:[.main:Level(value:82)])
        check(!maxima.showsEarbuds && maxima.details.count == 1,"У полноразмерных наушников нет футляра с зарядом")
        let mixed:[Fields] = [
            ["Name":title,"Group Identifier":"10:10:10:10:10:10","Part Identifier":"Right","Current Capacity":82,"Is Charging":false],
            ["Name":title,"Group Identifier":"ble","Part Identifier":"Left","Current Capacity":96,"Is Charging":true],
            ["Name":title,"Group Identifier":"ble","Part Identifier":"Right","Current Capacity":88,"Is Charging":true],
            ["Name":"Футляр AirPods","Group Identifier":"ble","Part Identifier":"Case","Current Capacity":31]]
        for arranged in [mixed,Array(mixed.reversed())] {
            var example = joined
            MacReports.supplement(&example,power:arranged)
            check(example.devices.count == 2 && example.devices[0].levels[.right] == Level(value:82,charging:false),"Приоритет активного наушника")
            check(example.devices[0].levels[.left] == Level(value:96,charging:true),"Статус зарядки второго наушника")
            check(example.devices[0].levels[.box]?.value == 31,"Футляр с отдельным именем")
        }
        var scanner = ScanGate()
        check(scanner.begin(manual:true,now:0),"Первый поиск")
        check(!scanner.begin(manual:true,now:1),"Нет параллельного ручного поиска")
        scanner.end()
        check(!scanner.begin(manual:false,now:5),"Таймер после пробуждения не дублирует поиск")
        check(scanner.begin(manual:false,now:60),"Следующий цикл")
        for manual in [true,false] {
            let rule = PollPolicy(manual:manual,passive:false,legacyEnabled:true)
            for legacy in [true,false] {
                check(rule.decide(headset:true,legacy:legacy,age:nil,audioIdle:{false},inputIdle:{true}) == .waitForAudio,"Активный или неизвестный звук")
                check(rule.decide(headset:true,legacy:legacy,age:nil,audioIdle:{true},inputIdle:{true}) == .read,"Тишина")
                check(rule.decide(headset:true,legacy:legacy,age:10,audioIdle:{true},inputIdle:{true}) == .cached,"Повторный поиск использует кеш")
            }
            let quiet = PollPolicy(manual:manual,passive:true,legacyEnabled:true)
            for headset in [true,false] {
                check(quiet.decide(headset:headset,legacy:false,age:nil,audioIdle:{true},inputIdle:{true}) == .skip,"Пассивный режим")
            }
            check(rule.decide(headset:false,legacy:false,age:nil,audioIdle:{true},inputIdle:{false}) == (manual ? .read : .waitForInput),"Ввод при работе мыши")
        }
        let rule = PollPolicy(manual:false,passive:false,legacyEnabled:false)
        check(rule.decide(headset:true,legacy:true,age:nil,audioIdle:{true},inputIdle:{true}) == .skip,"Старый приёмник отключён")
        check(rule.decide(headset:false,legacy:false,age:160,audioIdle:{true},inputIdle:{true}) == .cached,"Кеш мыши")
        check(rule.decide(headset:false,legacy:false,age:181,audioIdle:{true},inputIdle:{true}) == .read,"Обновление после паузы")
        let truncated = Fake()
        truncated.input = [[[6,0x5a]],[[6,0x5a]]]
        truncated.feature = [[6]]
        check(G435.readClassic(truncated) == nil && truncated.output.last?.0[1] == 8,"Выход при оборванном ответе")
        var gate = WarningGate()
        var old = d
        old.stale = true
        check(gate.check(old,threshold:20).isEmpty,"Пропустить старый замер")
        let first = gate.check(d,threshold:20)
        check(first.count == 1 && first[0].1.contains("Футляр"),"Отдельный порог футляра")
        check(gate.check(d,threshold:20).isEmpty,"Не повторять")
        check(WarningGate.key(d.id).count == 44,"Хеш вместо адреса")
        var mouse = s.devices[2]
        check(gate.check(mouse,threshold:20).isEmpty,"Нет данных")
        func warn(_ n:Int,_ charging:Bool = false) -> Bool {
            mouse.levels[.main] = Level(value:n,charging:charging)
            return !gate.check(mouse,threshold:20).isEmpty
        }
        check(!warn(21) && warn(20) && !warn(19),"Граница порога")
        check(!warn(22) && !warn(20),"Колебание уровня")
        check(!warn(24) && warn(17),"Повторный разряд")
        check(!warn(5,true) && warn(5),"Не уведомлять о заряжающемся устройстве")
        var restored = WarningGate(warned:gate.warned)
        check(restored.check(mouse,threshold:20).isEmpty,"Повторный запуск")
        check(Ardor.request.count == 17 && Ardor.request.reduce(0,&+) == 0x55,"Контрольная сумма запроса")
        for id:UInt8 in [8,9] {
            var reply:[UInt8] = [id,4,0,0,0,2,47,1] + Array(repeating:0,count:8)
            reply.append(0x55 &- reply.reduce(0,&+))
            let fake = Fake()
            fake.input = [[[1,2],reply]]
            check(Ardor.read(fake,feature:id == 9) == Level(value:47,charging:true),"Разбор ответа мыши")
            check(fake.output[0].2 == (id == 9),"Режим отчёта мыши")
            reply[6] = 15
            check(Ardor.parse(reply) == nil,"Повреждённая сумма")
        }
        check(HIDPlus.decode([43,0,1],precise:true).0 == Level(value:43,charging:true),"Заряд HID++")
        check(HIDPlus.decode([0,2,0],precise:false).1 == "Низкий","Качественная шкала")
        check(HIDPlus.decode([255,0,0],precise:true).0 == nil,"Нет ложных процентов")
        check(G435.crc(Array("123456789".utf8)) == 0x31c3,"CRC-16/XMODEM")
        check(G435.voltage([7,0,6,0x82,0,105,0]) == nil,"Отбросить ответ самого приёмника")
        check(G435.estimate(3150) == 0 && G435.estimate(4310) == 100,"Оценка напряжения")
        check((2800...4400).allSatisfy{ G435.estimate($0) <= G435.estimate($0+1) },"Монотонность шкалы")
        let newer = Fake()
        newer.input = Array(repeating:[],count:6) + [[[0x50,0x49,7,0,6,0x85,0,0xe2,0x0e]]]
        check(G435.readModern(newer) == 3810 && newer.output.count == 8,"Обмен с 0ADF")
        check(newer.output.allSatisfy { $0.0.count == 64 && $0.1 == 0 },"Длина кадров")
        check(newer.output.last!.0[4] == 2,"Закрытие сеанса 0ADF")
        let legacy = Fake()
        legacy.input = Array(repeating:[[6,0x5a]],count:4)
        legacy.feature = [[6,255],[6,2,0,0xe3,1],[6,7,0,6,0x82,0,0xe2,0x0e]]
        check(G435.readClassic(legacy) == 3810,"Обмен с 0ACB")
        check(legacy.output.map{$0.0[1]} == [1,4,4,8] && legacy.output[1].0[10] == 0xe3,"Порядок, контроль связи до заряда")
        let fail = Fake()
        fail.input = [[[6,0x5a]],[[6,0x5a]]]
        fail.failAt = 2
        check(G435.readClassic(fail) == nil && fail.output.last!.0[1] == 8,"Завершение при сбое")
        print("Успешных проверок: \(count)")
    }
}
