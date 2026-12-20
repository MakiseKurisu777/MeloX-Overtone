#if CLARIA_PAD18
import SwiftUI
import UIKit
import Darwin
import Synchronization
import AVFoundation
import ZIPFoundation

// No user strings, network payloads, URLs, account IDs, audio or lyric content.
nonisolated final class PadLog: @unchecked Sendable {
    static let shared = PadLog()
    static let enabled = Atomic<Bool>(true)
    static let pcm = Atomic<Int>(0)
    static let skipped = Atomic<Int>(0)
    static let elapsed = Atomic<Int>(0)
    static let lastAck = Atomic<UInt64>(0)
    static let active = Atomic<Bool>(false)
    static let pending = Atomic<Bool>(false)
    static let legacy = Atomic<Bool>(false)
    static let probeDuration = Atomic<Bool>(false)
    static func now() -> UInt64 { DispatchTime.now().uptimeNanoseconds }
    static func ms(_ start: UInt64) -> Int { Int((now() &- start)/1_000_000) }
    static func event(_ text: String) {
        guard enabled.load(ordering: .relaxed) else { return }
        let time = now()/1_000_000
        let log = shared
        log.io.async { log.append("\(time) \(text)") }
    }
    static func measure<T>(_ name: String, _ work: () -> T) -> T {
        guard enabled.load(ordering: .relaxed) else { return work() }
        let begin = now()
        defer {
            let us = (now() &- begin)/1000
            if us > 1500 || name == "clock" || name == "duration" || name == "checkpoint" {
                event("span \(name) start=\(begin/1_000_000) us=\(us)")
            }
        }
        return work()
    }
    private let io = DispatchQueue(label:"Claria.Diagnostics.IO",qos:.utility)
    private let root = URL.cachesDirectory.appending(path:"PadTraceV1",directoryHint:.isDirectory)
    private var handle: FileHandle?
    private var size = 0
    private var recent = [String]()
    private var problem = ""
    private func append(_ line:String) {
        recent.append(line)
        if recent.count > 200 { recent.removeFirst(50) }
        do {
            let fm = FileManager.default
            let current = root.appending(path:"current.log")
            if handle == nil {
                try fm.createDirectory(at:root,withIntermediateDirectories:true)
                if !fm.fileExists(atPath:current.path) { try Data().write(to:current) }
                handle = try FileHandle(forWritingTo:current)
                size = Int(try handle!.seekToEnd())
            }
            if size >= 3_000_000 {
                try handle?.close()
                handle = nil
                let previous = root.appending(path:"previous.log")
                try Data(contentsOf:current).write(to:previous,options:.atomic)
                try Data().write(to:current,options:.atomic)
                size = 0
                try appendAfterRotation(current)
            }
            let data = Data((line+"\n").utf8)
            try handle?.write(contentsOf:data)
            size += data.count
            problem = ""
        } catch {
            handle = nil
            problem = "写入失败 \((error as NSError).code)"
        }
    }
    private func appendAfterRotation(_ url: URL) throws {
        handle = try FileHandle(forWritingTo:url)
    }
    func preview() async -> String {
        await withCheckedContinuation { c in
            io.async { c.resume(returning: ([self.problem]+self.recent.suffix(40).reversed()).joined(separator:"\n")) }
        }
    }
    func export() async throws -> URL {
        try await withCheckedThrowingContinuation { c in
            io.async {
                do {
                    try self.handle?.synchronize()
                    if !self.problem.isEmpty { throw CocoaError(.fileWriteUnknown) }
                    let url = FileManager.default.temporaryDirectory.appending(path:"Claria-Pad18-\(UUID().uuidString.prefix(8)).zip")
                    try FileManager.default.zipItem(at:self.root,to:url,compressionMethod:.deflate)
                    c.resume(returning:url)
                } catch { c.resume(throwing:error) }
            }
        }
    }
}

// Read only this process's own main thread. Never suspend it. Reject incomplete
// or out-of-range frames. Keep only image names and relative code offsets.
nonisolated struct PadStack: Sendable {
    let thread: mach_port_t
    let top: UInt64
    let low: UInt64
    init() {
        let p = pthread_self()
        thread = pthread_mach_thread_np(p)
        top = UInt64(UInt(bitPattern:pthread_get_stackaddr_np(p)))
        low = top - UInt64(pthread_get_stacksize_np(p))
    }
    func capture() -> String {
        #if arch(arm64)
        var state = arm_thread_state64_t()
        var n = mach_msg_type_number_t(MemoryLayout.size(ofValue:state)/4)
        let kr = withUnsafeMutablePointer(to:&state) {
            $0.withMemoryRebound(to:natural_t.self,capacity:Int(n)) {
                thread_get_state(thread,thread_state_flavor_t(ARM_THREAD_STATE64),$0,&n)
            }
        }
        guard kr == KERN_SUCCESS else { return "unavailable=\(kr)" }
        let mask: UInt64 = 0x0000_ffff_ffff_ffff
        var addresses = [state.__pc & mask, state.__lr & mask]
        var fp = state.__fp & mask
        for _ in 0..<28 {
            guard fp >= low, fp <= top - 16, fp % 16 == 0 else { break }
            var frame = (UInt64(0),UInt64(0))
            var read: vm_size_t = 0
            let rc = withUnsafeMutablePointer(to:&frame) {
                vm_read_overwrite(mach_task_self_,vm_address_t(fp),16,vm_address_t(UInt(bitPattern:$0)),&read)
            }
            guard rc == KERN_SUCCESS, read == 16, frame.0 > fp else { break }
            addresses.append(frame.1 & mask)
            fp = frame.0
        }
        return addresses.compactMap { address -> String? in
            var info = Dl_info()
            guard let p = UnsafeRawPointer(bitPattern:UInt(address)), dladdr(p,&info) != 0,
                  let name = info.dli_fname, let image = info.dli_fbase else { return nil }
            let offset = UInt(address) &- UInt(bitPattern:image)
            let module = String(cString:name).split(separator:"/").last ?? "?"
            let label = info.dli_sname.map { String(String(cString:$0).prefix(80)) } ?? ""
            return "\(module)+0x\(String(offset,radix:16)):\(label)"
        }.joined(separator:"|")
        #else
        return "unsupported"
        #endif
    }
}

@MainActor final class PadMonitor: NSObject {
    static let shared = PadMonitor()
    private var link: CADisplayLink?
    private var watchdog: DispatchSourceTimer?
    private var previous = 0.0, epoch = 0.0
    private var samples = [Int]()
    private var costs = [String:Int]()
    private var counts = [String:Int]()
    private var phase = "home"
    private var playing = false
    private var playerOpen = false
    private var lastCPU = 0.0
    private var lastWall = 0.0
    private var lastRate = 0
    private var sceneActive = false
    private var started = false
    var recording = true
    static func count(_ key:String) {
        if shared.recording { shared.counts[key,default:0] += 1 }
    }
    static func cost(_ key:String,from start:UInt64) {
        guard shared.recording else { return }
        let us = Int((PadLog.now() &- start)/1000)
        shared.costs[key,default:0] += us
        if us >= 3000 { PadLog.event("slow \(key) us=\(us)") }
    }
    func context(tab:String?=nil, play:Bool?=nil, open:Bool?=nil) {
        if let tab { phase=tab }
        if let play { playing=play }
        if let open { playerOpen=open }
        PadLog.event("context tab=\(phase) play=\(playing) player=\(playerOpen)")
    }
    func start() {
        guard !started else { return }
        started=true
        let defaults = UserDefaults.standard
        recording = !defaults.bool(forKey:"pad.trace.disabled")
        PadLog.enabled.store(recording,ordering:.relaxed)
        let nc=NotificationCenter.default
        nc.addObserver(self,selector:#selector(foreground),name:UIApplication.didBecomeActiveNotification,object:nil)
        nc.addObserver(self,selector:#selector(background),name:UIApplication.willResignActiveNotification,object:nil)
        nc.addObserver(self,selector:#selector(memory),name:UIApplication.didReceiveMemoryWarningNotification,object:nil)
        let stack=PadStack()
        let q=DispatchQueue(label:"Claria.MainProbe",qos:.userInitiated)
        let timer=DispatchSource.makeTimerSource(queue:q)
        timer.schedule(deadline:.distantFuture)
        timer.setEventHandler {
            guard PadLog.active.load(ordering:.acquiring) else { return }
            let last=PadLog.lastAck.load(ordering:.acquiring)
            let delay=PadLog.ms(last)
            if delay >= 85 && delay <= 1500 {
                PadLog.event("main_late ms=\(delay) stack=\(stack.capture())")
            }
            if !PadLog.pending.exchange(true,ordering:.acquiringAndReleasing) {
                let sent=PadLog.now()
                DispatchQueue.main.async {
                    let ms=PadLog.ms(sent)
                    if ms>=35 && PadLog.active.load(ordering:.relaxed) { PadLog.event("main_queue_wait ms=\(ms)") }
                    PadLog.lastAck.store(PadLog.now(),ordering:.releasing)
                    PadLog.pending.store(false,ordering:.releasing)
                }
            }
        }
        timer.resume()
        watchdog=timer
        if UIApplication.shared.applicationState == .active { foreground() }
    }
    func setRecording(_ on:Bool) {
        if !on { PadLog.event("monitor off") }
        recording=on
        PadLog.enabled.store(on,ordering:.relaxed)
        UserDefaults.standard.set(!on,forKey:"pad.trace.disabled")
        configure()
    }
    @objc private func memory() { PadLog.event("memory_warning") }
    @objc private func foreground() { sceneActive=true; configure() }
    @objc private func background() { sceneActive=false; configure(); PadLog.event("inactive") }
    private func configure() {
        let active=sceneActive && recording
        PadLog.lastAck.store(PadLog.now(),ordering:.releasing)
        PadLog.active.store(active,ordering:.releasing)
        if active {
            watchdog?.schedule(deadline:.now(),repeating:.milliseconds(50),leeway:.milliseconds(4))
        } else {
            watchdog?.schedule(deadline:.distantFuture)
        }
        link?.invalidate()
        link=nil
        previous=0; epoch=0; lastWall=0
        samples.removeAll()
        guard active else { return }
        let screen=UIScreen.main
        let d=UIDevice.current
        PadLog.event("session utc=\(Date.now.ISO8601Format()) build=\(Bundle.main.appReleaseVersion) system=\(d.systemVersion) screen=\(screen.nativeBounds.size) maxHz=\(screen.maximumFramesPerSecond) legacy=\(PadLog.legacy.load(ordering:.relaxed)) duration1s=\(PadLog.probeDuration.load(ordering:.relaxed))")
        context()
        let l=CADisplayLink(target:self,selector:#selector(frame(_:)))
        l.add(to:.main,forMode:.common)
        link=l
    }
    @objc private func frame(_ l:CADisplayLink) {
        let t=l.timestamp
        defer { previous=t }
        guard previous>0,t>previous else { epoch=t;return }
        let gap=Int(((t-previous)*1000).rounded())
        let target=max(1,Int(((l.targetTimestamp-t)*1000).rounded()))
        if target != lastRate { lastRate=target; PadLog.event("target_ms=\(target)") }
        samples.append(gap)
        if gap>=max(24,target*2-2) { PadLog.event("frame_gap ms=\(gap) target=\(target) dispatchLag=\(Int((CACurrentMediaTime()-t)*1000))") }
        guard t-epoch>=1 else { return }
        let ordered=samples.sorted()
        func pct(_ n:Int)->Int { ordered[max(0,(n*ordered.count+99)/100-1)] }
        var usage=rusage()
        getrusage(RUSAGE_SELF,&usage)
        let cpu=Double(usage.ru_utime.tv_sec+usage.ru_stime.tv_sec)+Double(usage.ru_utime.tv_usec+usage.ru_stime.tv_usec)/1e6
        let wall=CACurrentMediaTime()
        let load=lastWall>0 ? Int((cpu-lastCPU)*100/max(0.001,wall-lastWall)) : -1
        lastCPU=cpu;lastWall=wall
        var info=mach_task_basic_info()
        var n=mach_msg_type_number_t(MemoryLayout.size(ofValue:info)/4)
        let result=withUnsafeMutablePointer(to:&info) { p in
            p.withMemoryRebound(to:natural_t.self,capacity:Int(n)) { task_info(mach_task_self_,task_flavor_t(MACH_TASK_BASIC_INFO),$0,&n) }
        }
        let rss=result == KERN_SUCCESS ? Int(info.resident_size/1048576) : -1
        let process=ProcessInfo.processInfo
        let summary="stats tab=\(phase) play=\(playing) player=\(playerOpen) hz=\(Int((Double(samples.count)/(t-epoch)).rounded())) p95=\(pct(95)) p99=\(pct(99)) max=\(ordered.last!) cpuPct=\(load) rssMB=\(rss) thermal=\(process.thermalState.rawValue) lowPower=\(process.isLowPowerModeEnabled)"
        PadLog.event(summary)
        PadLog.event("frames_ms=\(samples.map(String.init).joined(separator:","))")
        PadLog.event("calls=\(counts) total_us=\(costs) pcm=\(PadLog.pcm.exchange(0,ordering:.relaxed)) skip=\(PadLog.skipped.exchange(0,ordering:.relaxed)) analysis_us=\(PadLog.elapsed.exchange(0,ordering:.relaxed))")
        counts.removeAll(keepingCapacity:true);costs.removeAll(keepingCapacity:true)
        samples.removeAll(keepingCapacity:true);epoch=t
    }
}
#endif
#if CLARIA_PAD18
struct PadDiagnosticsView: View {
    @State private var recording=PadMonitor.shared.recording
    @State private var legacy=PadLog.legacy.load(ordering:.relaxed)
    @State private var duration=PadLog.probeDuration.load(ordering:.relaxed)
    @State private var preview=""
    @State private var message=""
    @State private var archive:URL?
    @State private var busy=false
    var body:some View {
        Form {
            Section {
                Toggle("记录性能与事件",isOn:$recording)
                    .onChange(of:recording) { _,v in PadMonitor.shared.setRecording(v) }
                Button("插入时间标记") { PadLog.event("manual_marker") }.disabled(!recording)
                Button {
                    busy=true; archive=nil; message=""
                    Task {
                        defer { busy=false }
                        do {
                            PadLog.event("export")
                            archive=try await PadLog.shared.export()
                        } catch { message="打包失败，错误码 \((error as NSError).code)" }
                    }
                } label: {
                    Label(busy ? "正在打包…" : "生成日志 ZIP",systemImage:"archivebox")
                }.disabled(busy)
                if let archive {
                    ShareLink(item:archive) { Label("存储到文件或分享 ZIP",systemImage:"square.and.arrow.up") }
                }
                if !message.isEmpty { Text(message).foregroundStyle(.secondary) }
            } footer: {
                Text("仅保存在本机，约 6 MB 循环覆盖。记录设备系统、显示回调、主线程采样、播放状态与操作耗时。不写入账号、歌曲名、歌词和网络请求内容。ZIP 是生成时的快照。")
            }
            Section {
                Toggle("恢复每秒写入偏好设置",isOn:$legacy)
                    .onChange(of:legacy) { _,v in
                        PadLog.legacy.store(v,ordering:.relaxed)
                        PadLog.event("experiment legacy=\(v)")
                    }
                Toggle("恢复每秒检查曲长",isOn:$duration)
                    .onChange(of:duration) { _,v in
                        PadLog.probeDuration.store(v,ordering:.relaxed)
                        PadLog.event("experiment duration1s=\(v)")
                    }
            } header: { Text("单项对照实验") } footer: {
                Text("默认均关闭。用同一首歌在首页滚动 20 秒，再仅打开其中一项重测。两项同时打开接近上一版的定时行为。重启应用后恢复默认。")
            }
            Section("实时日志 · 最新在前") {
                Text(preview.isEmpty ? "等待采样" : preview)
                    .font(.system(.caption,design:.monospaced))
                    .textSelection(.enabled)
            }
        }
        .navigationTitle("性能诊断")
        .task {
            while !Task.isCancelled {
                preview = await PadLog.shared.preview()
                do { try await Task.sleep(for:.seconds(1)) } catch { return }
            }
        }
    }
}
#endif
