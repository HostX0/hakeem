import HakeemCore
import SwiftUI

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { a in
            let v = a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
        })
    }
    static let safe = Color(light: 0x0B7A6B, dark: 0x3FD0B6)
    static let onSafe = Color(light: 0xFFFFFF, dark: 0x06251F)
    static let tight = Color(light: 0x9A4A00, dark: 0xFFB766)
    static let used = Color(light: 0x5C8494, dark: 0x7FA3AF)
    static let quiet = Color.primary.opacity(0.7)
    static let cell = Color.primary.opacity(0.07)
}

extension Animation {
    static let page = Animation.spring(duration: 0.42, bounce: 0.12)
}

struct Card: ViewModifier {
    @SwiftUI.Environment(\.accessibilityReduceTransparency) var solid
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        if solid {
            content.background(Color(nsColor: .windowBackgroundColor), in: shape).clipShape(shape)
        } else if #available(macOS 26, *) {
            content.clipShape(shape).glassEffect(.regular, in: shape)
        } else {
            content.background(Blur().clipShape(shape)).clipShape(shape)
                .overlay(shape.strokeBorder(.white.opacity(0.25), lineWidth: 0.5))
        }
    }
    struct Blur: NSViewRepresentable {
        func makeNSView(context: Context) -> NSVisualEffectView {
            let v = NSVisualEffectView()
            v.material = .popover; v.blendingMode = .behindWindow; v.state = .active
            return v
        }
        func updateNSView(_ v: NSVisualEffectView, context: Context) {}
    }
}

struct Root: View {
    @ObservedObject var m: Model
    @SwiftUI.Environment(\.accessibilityReduceMotion) var still

    var body: some View {
        VStack {
            if m.open {
                ZStack(alignment: .top) {
                    switch m.page {
                    case .main: MainPage(m: m).transition(slide(-1))
                    case .plan: PlanPage(m: m).transition(slide(1))
                    case .decide: DecidePage(m: m).transition(slide(1))
                    case .settings: SettingsPage(m: m).transition(slide(1))
                    case .log: LogPage(m: m).transition(slide(1))
                    }
                }
                .frame(width: 328)
                .modifier(Card())
                .shadow(color: .black.opacity(0.22), radius: 22, y: 12)
                .transition(still ? .opacity : .scale(scale: 0.88, anchor: .top).combined(with: .opacity))
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 6).padding(.horizontal, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.layoutDirection, m.arabic ? .rightToLeft : .leftToRight)
        .environment(\.locale, Locale(identifier: m.arabic ? "ar_IQ@numbers=latn" : "en"))
        .font(.system(size: 13))
    }
    func slide(_ side: CGFloat) -> AnyTransition {
        still ? .opacity : .offset(x: side * (m.arabic ? -46 : 46)).combined(with: .opacity)
    }
}

// MARK: Parts

struct Header: View {
    @ObservedObject var m: Model
    var title: String
    var back: Page = .main
    var body: some View {
        ZStack {
            Text(title).font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
            HStack {
                RoundButton(icon: "chevron.backward", label: m.s("رجوع", "Back")) { withAnimation(.page) { m.problem = nil; m.page = back } }
                Spacer()
            }
        }.frame(height: 28)
    }
}

struct RoundButton: View {
    var icon: String, label: String, action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold)).frame(width: 28, height: 28)
                .background(Color.primary.opacity(over ? 0.14 : 0.07), in: Circle()).contentShape(Circle())
        }.buttonStyle(.plain).onHover { over = $0 }.accessibilityLabel(label).help(label)
    }
}

struct MainButton: View {
    var title: String, quiet = false, busy = false, action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if busy { ProgressView().controlSize(.small) }
                Text(title).font(.system(size: 14, weight: .semibold))
            }
            .frame(maxWidth: .infinity).frame(height: 42)
            .foregroundStyle(quiet || busy ? Color.primary : .onSafe)
            .background(quiet || busy ? Color.cell : .safe, in: Capsule()).contentShape(Capsule())
        }.buttonStyle(Press()).disabled(busy)
    }
    struct Press: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.scaleEffect(configuration.isPressed ? 0.975 : 1).animation(.spring(duration: 0.25), value: configuration.isPressed)
        }
    }
}

/// Keeps its colour while another app is in front, unlike the system switch.
struct Switch: ToggleStyle {
    func makeBody(configuration c: Configuration) -> some View {
        Button { withAnimation(.spring(duration: 0.3, bounce: 0.2)) { c.isOn.toggle() } } label: {
            Capsule().fill(c.isOn ? Color.safe : Color.primary.opacity(0.2)).frame(width: 38, height: 22)
                .overlay(alignment: c.isOn ? .trailing : .leading) {
                    Circle().fill(.white).shadow(color: .black.opacity(0.25), radius: 1.5, y: 1).padding(2)
                }.contentShape(Capsule())
        }.buttonStyle(.plain).accessibilityRepresentation { Toggle(isOn: c.$isOn) { c.label } }
    }
}

/// As tall as its content, up to a limit; scrolls beyond it.
struct Fit<Content: View>: View {
    var limit: CGFloat
    @ViewBuilder var content: Content
    @State private var height: CGFloat = 0
    var body: some View {
        ScrollView {
            content.background(GeometryReader { g in
                Color.clear.onAppear { height = g.size.height }.onChange(of: g.size.height) { _, h in height = h }
            })
        }.frame(height: min(limit, max(height, 1))).scrollBounceBehavior(.basedOnSize)
    }
}

struct Chip: View {
    var title: String, strong = false, action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12.5, weight: .medium)).padding(.horizontal, 13).frame(height: 28)
                .foregroundStyle(strong ? Color(light: 0xFFFFFF, dark: 0x2B1500) : .primary)
                .background(strong ? Color.tight : .cell, in: Capsule()).contentShape(Capsule())
        }.buttonStyle(MainButton.Press())
    }
}

struct Row<Trailing: View>: View {
    var title: String
    var action: (() -> Void)?
    @ViewBuilder var trailing: Trailing
    @State private var over = false
    var body: some View {
        let line = HStack { Text(title); Spacer(minLength: 8); trailing.foregroundStyle(Color.quiet) }
            .padding(.horizontal, 12).frame(minHeight: 42).contentShape(Rectangle())
        if let action {
            Button(action: action) { line.background(Color.primary.opacity(over ? 0.06 : 0)) }.buttonStyle(.plain).onHover { over = $0 }
        } else { line }
    }
}

struct Group<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }.background(Color.cell).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

struct Next: View {
    var text = ""
    var body: some View {
        HStack(spacing: 6) { Text(text).font(.system(size: 12)); Image(systemName: "chevron.forward").font(.system(size: 9, weight: .bold)) }
    }
}

/// The vial: used space, the part that is safe to clean, and clear glass for what is free.
struct Vial: View {
    var used: Double, safe: Double = 0, height: CGFloat = 38
    var body: some View {
        GeometryReader { g in
            let slice = safe > 0 ? max(8, g.size.width * safe) : 0
            HStack(spacing: 0) {
                Color.used.frame(width: max(0, g.size.width * used - slice))
                Color.safe.frame(width: slice)
                Spacer(minLength: 0)
            }
        }
        .frame(height: height)
        .background(Color.primary.opacity(0.08))
        .overlay(alignment: .top) {
            Capsule().fill(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0)], startPoint: .top, endPoint: .bottom))
                .frame(height: height * 0.24).padding(.horizontal, height * 0.32).padding(.top, height * 0.08)
        }
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
        .accessibilityHidden(true)
    }
}

// MARK: Pages

struct MainPage: View {
    @ObservedObject var m: Model
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(m.s("الحكيم", "Hakeem")).font(.system(size: 14, weight: .semibold))
                Spacer()
                RoundButton(icon: "gearshape", label: m.s("الإعدادات", "Settings")) { go(.settings) }
            }.frame(height: 28)
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(gb(m.disk.free)).font(.system(size: 50, weight: .semibold)).monospacedDigit().tracking(-1)
                    .foregroundStyle(m.level >= .tight ? Color.tight : .primary)
                    .contentTransition(.numericText(value: Double(m.disk.free)))
                Text(m.s("كيكا فارغة من \(gb(m.disk.total))", "GB free of \(gb(m.disk.total))")).font(.system(size: 15)).foregroundStyle(Color.quiet)
            }.padding(.top, 10).accessibilityElement(children: .combine)
            Text(sentence).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 18, alignment: .top).padding(.top, 2).contentTransition(.opacity)
            Vial(used: 1 - Double(m.disk.free) / Double(m.disk.total), safe: Double(m.readyBytes) / Double(m.disk.total)).padding(.top, 12)
            if m.plan != nil {
                Button { go(.plan) } label: {
                    HStack(spacing: 5) {
                        Circle().fill(m.readyBytes > 0 ? Color.safe : .used).frame(width: 8, height: 8)
                        Text(m.readyBytes > 0 ? m.s("ينظف بأمان \(gb(m.readyBytes))", "Safe to clean \(gb(m.readyBytes))") : m.s("ماكو شي ينظف", "Nothing to clean"))
                        if m.readyBytes > 0 { Image(systemName: "chevron.forward").font(.system(size: 8, weight: .bold)) }
                    }.font(.system(size: 12)).foregroundStyle(Color.quiet).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(m.readyBytes == 0).padding(.top, 7)
            }
            if let mem = m.memory {
                HStack { Text(m.s("الرام", "Memory")); Spacer(); Text(memoryWord(mem)).foregroundStyle(Color.quiet) }.padding(.top, 14)
                Vial(used: Double(mem.used) / Double(mem.total), height: 14).padding(.top, 6)
            }
            button.padding(.top, 18)
            Group {
                Row(title: m.s("تحتاج قرارك", "Needs your decision"), action: { go(.decide) }) { Next(text: count(m.openDecisions)) }
                Divider()
                Row(title: m.automatic ? m.s("يدير الماك وحده", "Looks after this Mac") : m.s("يفحص تلقائياً", "Checks automatically"), action: { go(.settings) }) { Next(text: SettingsPage.every(m)[m.interval]) }
            }.padding(.top, 12)
        }
        .padding(16)
        .animation(.easeOut(duration: 0.5), value: m.disk).animation(.page, value: m.phase)
    }

    func go(_ p: Page) { withAnimation(.page) { m.page = p } }

    var sentence: String {
        switch m.phase {
        case .scanning: return m.s("أفحص الماك. ما أمسح شي.", "Looking around. Nothing is removed.")
        case .cleaning(let what): return m.s("أنظف \(what)", "Cleaning \(what)")
        case .done(let bytes) where bytes >= gigabyte / 20: return m.s("رجعت \(gb(bytes)) كيكا. شغلك ما تأثر.", "Recovered \(gb(bytes)) GB. Your work was not touched.")
        case .done: return m.s("انمسحت، بس المساحة ما زادت لأنها كانت نسخ مشتركة.", "Removed, but no space came back: those files were shared copies.")
        case .nothing: return m.s("كل شي صار مستعمل، فما مسحت شي.", "Everything is in use now, so nothing was removed.")
        case .idle: break
        }
        if !m.started { return m.s("خلي أشوف الماك أول. ما أمسح شي قبل ما توافق.", "Let me look first. Nothing is removed until you agree.") }
        if m.automatic, let last = m.lastCheck {
            let time = last.date.formatted(.dateTime.hour().minute().locale(Locale(identifier: m.arabic ? "ar_IQ@numbers=latn" : "en")))
            switch last.outcome {
            case .cleaned(let b) where b >= gigabyte / 20: return m.s("رجعت \(gb(b)) كيكا وحدي، الساعة \(time).", "Recovered \(gb(b)) GB on my own at \(time).")
            case .waitingBusy: return m.s("الماك مشغول. أنتظر حتى ما أبطئ شغلك.", "Your Mac is busy. Waiting, so your work is not slowed down.")
            case .waitingBattery: return m.s("البطارية قليلة. أكمل من تشحن.", "The battery is low. I will continue when it is charging.")
            case .nothingSafe where m.daysLeft ?? 99 > 14: return m.s("نظفت كل الي أكدر عليه بأمان. الباقي يحتاج قرارك.", "Everything safe is already cleaned. The rest needs your decision.")
            default: break
            }
        }
        if !m.automatic, m.readyBytes >= gigabyte / 10, m.level >= .watch { return m.s("أكدر أرجع \(gb(m.readyBytes)) كيكا بأمان.", "I can safely recover \(gb(m.readyBytes)) GB.") }
        if let d = m.daysLeft, d <= 14 { return m.s("بهالسرعة القرص يمتلي خلال \(arabicDays(max(d, 1))).", d <= 1 ? "At this pace the disk fills up within a day." : "At this pace the disk fills up in \(d) days.") }
        if let g = m.grew { return m.s("\(g.name) زاد \(gb(g.bytes)) كيكا من آخر يوم.", "\(g.name) grew \(gb(g.bytes)) GB since the last day.") }
        if m.level >= .tight { return m.s("المساحة ضيقة، والباقي يحتاج قرارك.", "Space is tight, and the rest needs your decision.") }
        return m.s("الماك مرتاح. ما يحتاج شي هسه.", "Your Mac is fine. Nothing to do now.")
    }

    @ViewBuilder var button: some View {
        switch m.phase {
        case .scanning: MainButton(title: m.s("يفحص…", "Checking…"), busy: true) {}
        case .cleaning: MainButton(title: m.s("ينظف…", "Cleaning…"), busy: true) {}
        default:
            if m.plan == nil { MainButton(title: m.s("افحص الماك", "Check this Mac")) { Task { await m.scan() } } }
            else if m.automatic { MainButton(title: m.s("افحص هسه", "Check now"), quiet: true) { Task { await m.checkNow() } } }
            else if m.readyBytes > 0 { MainButton(title: m.s("شوف شنو ينظف", "See what to clean")) { go(.plan) } }
            else { MainButton(title: m.s("خليه يدير الماك وحده", "Let it look after this Mac")) { m.setAutomatic(true); Task { await m.checkNow() } } }
        }
    }
    func memoryWord(_ mem: Memory) -> String {
        switch mem.state {
        case .comfortable: m.s("مرتاح", "Comfortable")
        case .pressured: m.s("عليه ضغط", "Under pressure")
        case .choking: m.s("مختنق", "Overloaded")
        }
    }
    func count(_ n: Int) -> String {
        if !m.arabic { return n == 0 ? "None" : "\(n)" }
        return switch n { case 0: "ماكو"; case 1: "واحد"; case 2: "اثنين"; default: "\(n)" }
    }
}

struct PlanPage: View {
    @ObservedObject var m: Model
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Header(m: m, title: m.s("شنو ينظف", "What will be cleaned"))
            Text(m.ready.contains { $0.kind == .archive }
                 ? m.s("ترجع وحدها من تحتاجها، ما عدا أرشيفات التطبيقات القديمة: مسحها نهائي.",
                       "This comes back by itself when needed, except old app archives: those are gone for good.")
                 : m.s("كلها ترجع وحدها من تحتاجها. أول بناء بعد التنظيف ياخذ وقت أطول.",
                       "All of this comes back by itself when needed. The first build afterwards takes longer."))
                .foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
            Fit(limit: 300) {
                Group {
                    ForEach(Array(m.ready.enumerated()), id: \.element.id) { i, c in
                        if i > 0 { Divider() }
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(kind(c)).lineLimit(1)
                                Text(c.label).font(.system(size: 11)).foregroundStyle(Color.quiet).lineLimit(1).truncationMode(.middle)
                                    .environment(\.layoutDirection, .leftToRight)
                            }
                            Spacer(minLength: 4)
                            Text(size(c.bytes)).monospacedDigit().foregroundStyle(Color.quiet)
                        }.padding(.horizontal, 12).padding(.vertical, 7).help(c.path)
                    }
                }
            }
            MainButton(title: m.s("نظّف \(gb(m.readyBytes)) كيكا", "Clean \(gb(m.readyBytes)) GB")) {
                withAnimation(.page) { m.page = .main }
                Task { await m.clean() }
            }
            HStack {
                Text(m.s("دير الماك وحدك بعد هالمرة", "Look after this Mac on your own from now on"))
                Spacer()
                Toggle("", isOn: .init(get: { m.automatic }, set: m.setAutomatic)).labelsHidden().toggleStyle(Switch())
            }.padding(.horizontal, 2)
        }.padding(16)
    }
    func kind(_ c: Candidate) -> String {
        switch c.kind {
        case .packages: m.s("مكتبات مشروع ساكن", "Packages of an idle project")
        case .build: m.s("ملفات بناء مشروع ساكن", "Build files of an idle project")
        case .cache: m.s("كاش أداة مو شغالة", "Cache of a tool not in use")
        case .app: m.s("كاش برنامج مسدود", "Cache of a closed app")
        case .temp: m.s("ملفات مؤقتة متروكة", "Leftover temporary files")
        case .archive: m.s("أرشيف قديم، وعندك أحدث منه", "Old archive, a newer one exists")
        }
    }
    func size(_ b: Int64) -> String {
        b >= gigabyte ? m.s("\(gb(b)) كيكا", "\(gb(b)) GB") : m.s("\(b / 1_000_000) ميكا", "\(b / 1_000_000) MB")
    }
}

struct DecidePage: View {
    @ObservedObject var m: Model
    @State private var sure: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Header(m: m, title: m.s("تحتاج قرارك", "Needs your decision"))
            Text(m.s("هاي ما أمسحها وحدي. الملفات الي توافق عليها تروح لسلة المهملات، والمساحة ترجع من تفرغها.",
                     "I never remove these on my own. Files you approve go to the Trash, and space returns when you empty it."))
                .foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true).padding(.vertical, 4)
            if let p = m.problem {
                Text(m.s("ما كدرت أكمل: \(p). جربها من الفايندر.", "Could not finish: \(p). Try it in Finder.")).foregroundStyle(Color.tight)
            }
            if m.decisions.isEmpty { Text(m.s("ماكو شي ينتظرك.", "Nothing is waiting for you.")).frame(maxWidth: .infinity).padding(.vertical, 18) }
            Fit(limit: 430) {
                VStack(spacing: 8) { ForEach(m.decisions) { item($0) } }
            }
        }.padding(16)
    }
    func item(_ d: Decision) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(name(d)).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                Text(m.s("\(gb(d.bytes)) كيكا", "\(gb(d.bytes)) GB")).fontWeight(.semibold).monospacedDigit().fixedSize()
            }
            Text(reason(d)).font(.system(size: 12.5)).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
            if d.action != .none {
                HStack(spacing: 8) {
                    if case .quit = d.action { Chip(title: m.s("سدّه", "Quit")) { withAnimation(.page) { m.act(on: d) } } }
                    if case .trash = d.action {
                        Chip(title: sure == d.id ? m.s("أكيد؟ انقله", "Sure? Move it") : m.s("للسلة", "Move to Trash"), strong: sure == d.id) {
                            withAnimation(.page) { if sure == d.id { m.act(on: d); sure = nil } else { sure = d.id } }
                        }
                    }
                    if d.canReveal { Chip(title: m.s("اعرضه بالفايندر", "Show in Finder")) { m.reveal(d) } }
                }.padding(.top, 5)
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.cell, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .transition(.scale(scale: 0.95).combined(with: .opacity))
    }
    func name(_ d: Decision) -> String {
        switch d.reason {
        case .sharedCopy: d.name
        case .restart: m.s("إعادة تشغيل الماك", "Restart this Mac")
        case .driveCache: m.s("كاش Google Drive", "Google Drive cache")
        default: d.name
        }
    }
    func reason(_ d: Decision) -> String {
        switch d.reason {
        case .oldDownload(let days): m.s("ملف بالتنزيلات من \(arabicDays(days)).", "In Downloads for \(days) days.")
        case .sharedCopy: m.s("مشتركة ويا نسخة ثانية. مسح وحدة منهن ما يرجع المساحة، لازم الثنتين. شوف يا هي الأصل قبل ما تمسح.", "Shared with another copy. Deleting one frees nothing until both are gone. Check which is the original first.")
        case .forgotten(let days): m.s("ملف كبير داخل مشاريعك، ما تغير من \(arabicDays(days)). إذا ما تحتاجه امسحه.", "A large file in your projects, unchanged for \(days) days. Delete it if you no longer need it.")
        case .emulator: m.s("محاكي أندرويد. ينمسح ويا كل التطبيقات والحسابات الي بداخله.", "Android emulator. Every app and account inside it goes too.")
        case .driveCache: m.s("ممكن بيه ملفات ما انرفعت. تأكد إن المزامنة كاملة، ونظفه من برنامج Drive نفسه.", "It may hold files that were never uploaded. Check that sync is complete, then clear it in the Drive app.")
        case .idleApp(let h): m.s("رام. مفتوح وما استعملته من \(h) ساعات. يسألك عن الحفظ قبل ما ينسد.", "Memory. Open but unused for \(h) hours. It can ask you to save before closing.")
        case .restart(let days): m.s("شغال من \(arabicDays(days))، وهاي المساحة ماخذتها الذاكرة المؤقتة على القرص.", "Running for \(days) days. This much disk is used as extra memory.")
        }
    }
}

extension Decision {
    var canReveal: Bool { switch action { case .trash, .show: true; case .quit, .none: false } }
}

struct SettingsPage: View {
    @ObservedObject var m: Model
    static func every(_ m: Model) -> [String] {
        m.arabic ? ["كل 10 دقائق", "كل 30 دقيقة", "كل ساعة", "كل 6 ساعات"] : ["Every 10 min", "Every 30 min", "Every hour", "Every 6 hours"]
    }
    @Namespace private var pill
    var body: some View {
        let names = m.arabic ? ["10 دقائق", "30 دقيقة", "ساعة", "6 ساعات"] : ["10 min", "30 min", "1 hour", "6 hours"]
        VStack(alignment: .leading, spacing: 12) {
            Header(m: m, title: m.s("الإعدادات", "Settings"))
            Text(m.s("كل شكد يفحص؟", "How often to check")).fontWeight(.semibold)
            HStack(spacing: 0) {
                ForEach(0..<4, id: \.self) { i in
                    Button { withAnimation(.spring(duration: 0.38, bounce: 0.25)) { m.interval = i } } label: {
                        Text(names[i]).font(.system(size: 12.5, weight: m.interval == i ? .semibold : .regular))
                            .frame(maxWidth: .infinity).frame(height: 28)
                            .background { if m.interval == i { Capsule().fill(Color.primary.opacity(0.14)).matchedGeometryEffect(id: "p", in: pill) } }
                            .contentShape(Capsule())
                    }.buttonStyle(.plain).accessibilityAddTraits(m.interval == i ? .isSelected : [])
                }
            }.padding(3).background(Color.cell, in: Capsule())
            Group {
                Row(title: m.s("يدير الماك وحده", "Look after this Mac")) { toggle(.init(get: { m.automatic }, set: m.setAutomatic)) }
                Divider()
                Row(title: m.s("يمسح أرشيفات التطبيقات القديمة", "Remove old app archives")) { toggle(m.$oldArchives) }
                Divider()
                Row(title: m.s("ينبهني إذا ضاقت", "Notify me when space is tight")) { toggle(m.$notify) }
                Divider()
                Row(title: m.s("يشتغل ويا الماك", "Open at login")) { toggle(.init(get: { m.opensAtLogin }, set: { m.opensAtLogin = $0 })) }
            }
            Group {
                Row(title: m.s("أضف مجلد مشاريع", "Add a projects folder"), action: m.addFolder) { Next(text: m.extraRoots.isEmpty ? "" : "\(m.extraRoots.count)") }
                Divider()
                Row(title: m.s("سجل الي انمسح", "Cleaning log"), action: { withAnimation(.page) { m.page = .log } }) { Next() }
                Divider()
                Row(title: m.s("اللغة", "Language"), action: { withAnimation(.page) { m.lang = m.arabic ? "en" : "ar" } }) { Text(m.s("العربية", "English")).font(.system(size: 12)) }
                Divider()
                Row(title: m.s("سد الحكيم", "Quit Hakeem"), action: { NSApp.terminate(nil) }) { EmptyView() }
            }
            Text(m.s("يقرر وحده شنو ينظف وشوكت، ويبدي بالي ما تحس بيه. ما يلمس مستنداتك وصورك ومحادثاتك وسورس مشاريعك.",
                     "It decides what to clean and when, starting with what you will miss least. Documents, photos, chats and source code are never touched."))
                .font(.system(size: 12.5)).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
        }.padding(16)
    }
    func toggle(_ on: Binding<Bool>) -> some View { Toggle("", isOn: on).labelsHidden().toggleStyle(Switch()) }
}

struct LogPage: View {
    @ObservedObject var m: Model
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Header(m: m, title: m.s("سجل الي انمسح", "Cleaning log"), back: .settings)
            if m.history.isEmpty { Text(m.s("بعد ما انمسح شي.", "Nothing has been removed yet.")).foregroundStyle(Color.quiet).frame(maxWidth: .infinity).padding(.vertical, 24) }
            Fit(limit: 380) {
                VStack(spacing: 8) {
                    ForEach(m.history.reversed()) { e in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(e.date, format: .dateTime.day().month().hour().minute()).fontWeight(.semibold)
                                Spacer()
                                Text("+\(gb(e.gained))").monospacedDigit().foregroundStyle(Color.safe).environment(\.layoutDirection, .leftToRight)
                            }
                            if let n = e.joined {
                                Text(m.s("ضم \(n) ملف مكرر بدون ما يمسح شي", "Joined \(n) identical files, nothing removed")).font(.system(size: 11)).foregroundStyle(Color.quiet)
                            } else { ForEach(e.items, id: \.path) { i in
                                Text(i.label).font(.system(size: 11)).foregroundStyle(Color.quiet).lineLimit(1).truncationMode(.middle).help(i.path)
                                    .environment(\.layoutDirection, .leftToRight)
                            } }
                        }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Color.cell, in: RoundedRectangle(cornerRadius: 16))
                    }
                }
            }
        }.padding(16)
    }
}

func arabicDays(_ n: Int) -> String {
    switch n { case 1: "يوم"; case 2: "يومين"; case 3...10: "\(n) أيام"; default: "\(n) يوم" }
}
