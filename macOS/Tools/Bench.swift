import Foundation
import Darwin
@main struct Bench {
    static func main() {
        for n in 1...6 {
            let time = ProcessInfo.processInfo.systemUptime, cpu = clock()
            let data = autoreleasepool { MacReports.collect(manual:false,classic:false) }
            let wall = (ProcessInfo.processInfo.systemUptime-time)*1000, work = Double(clock()-cpu)*1000/Double(CLOCKS_PER_SEC)
            var usage = rusage()
            getrusage(RUSAGE_SELF,&usage)
            var children = rusage()
            getrusage(RUSAGE_CHILDREN,&children)
            let child_ms = 1000*Double(children.ru_utime.tv_sec + children.ru_stime.tv_sec) + Double(children.ru_utime.tv_usec + children.ru_stime.tv_usec)/1000
            print(n,data.devices.count,data.devices.filter{$0.isRadio}.count,wall,work,usage.ru_maxrss, child_ms,children.ru_maxrss)
            usleep(275000)
        }
    }
}
