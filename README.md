# Hakeem · الحكيم

A small menu bar app that keeps a developer's Mac from filling up. It removes only files that come back by themselves, such as build output and tool caches, and only when nothing is using them.

[العربية](#العربية)

![Hakeem's pages, with sample data](design/app-en.png)

## What it does

- **Checks on a timer, cleans only when it is worth it.** Every 10 minutes, 30 minutes, hour or 6 hours it looks at free space. How much it cleans depends on how tight the disk is.
- **Learns.** A cache or build folder that keeps coming back after cleaning is in use, so it is left alone for longer each time.
- **Looks ahead.** It follows the pace at which the disk fills up, tells you how many days are left, and starts earlier when there are only a few.
- **Shows real numbers.** Files copied on APFS share their data, so deleting one copy may free nothing. Hakeem counts only what you would really get back, and points out large folders whose data is shared.
- **Leaves the big calls to you.** Old downloads, an Android emulator, or idle apps holding memory are listed with their size and a reason. Files you approve go to the Trash.
- **Is honest about memory.** It does not "free" RAM by force, which only slows a Mac down. It stops forgotten Gradle and Kotlin helpers and suggests closing apps you have not used for hours.

Nothing is removed until you agree, and automatic cleaning is off until you turn it on.

## What it can remove

`node_modules`, `Pods`, `.dart_tool`, `.next`, `.turbo`, .NET `bin` and `obj`, Cargo `target`, SwiftPM `.build`, Xcode DerivedData, leftover Xcode and Flutter temporary folders, and the caches of Gradle, npm, Yarn, NuGet, CocoaPods, SwiftPM, Go, pip and Homebrew.

A project folder is removed only when all of this is true, and it is checked again right before removal:

1. The project file that rebuilds it is next to it, with a lockfile for packages.
2. In a Git repository, it is ignored and holds no tracked file.
3. No running program has it open, and the project has been idle long enough.
4. It is not a link, not in a cloud folder, and holds no databases, keys or similar files.

If a check cannot be completed, the folder stays. [LOGIC.md](LOGIC.md) has the full rules, in Arabic.

## Privacy

No network access, no telemetry, no administrator password. Its log stays in `~/Library/Application Support/Hakeem`.

## Build it

You need macOS 14 or later and Xcode 26 or later. There is no ready-made download yet.

```bash
git clone https://github.com/HostX0/hakeem.git
cd hakeem
scripts/build-app.sh
open dist/Hakeem.app
```

To see what it would clean without opening the app or removing anything:

```bash
dist/Hakeem.app/Contents/MacOS/Hakeem --scan
```

Run the tests with `swift test`. They build a pretend home folder full of traps and fail if anything protected is removed.

## Status

Version 0.1, an early release. It has been used on one Apple silicon Mac with macOS 27. macOS 14 and 15 and Intel Macs are untested. Look through the list before your first cleaning, and keep backups as you always should.

## العربية

<div dir="rtl">

برنامج صغير بالشريط العلوي يمنع الماك من الامتلاء. يمسح فقط الملفات الي ترجع وحدها، مثل ملفات البناء وكاش أدوات البرمجة، وبس إذا ماكو شي يستعملها.

- **يفحص كل فترة وينظف لما يستحق:** كل 10 دقائق، نصف ساعة، ساعة، أو 6 ساعات. وكمية التنظيف حسب ضيق المساحة.
- **يتعلم:** الكاش الي يرجع كل مرة معناه مستعمل، فيتركه فترة أطول.
- **يتوقع:** يحسب سرعة امتلاء القرص، ويكلك كم يوم باقي، ويبدي أبكر إذا الوقت قليل.
- **أرقام حقيقية:** يحسب بس المساحة الي ترجع فعلاً، ويراويك المجلدات الكبيرة الي بياناتها مشتركة ويا نسخة ثانية.
- **القرارات الكبيرة إلك:** التنزيلات القديمة والمحاكي والبرامج المتروكة تطلع بقائمة ويا الحجم والسبب، والملفات الي توافق عليها تروح للسلة.
- **صادق بالرام:** ما يفرغها بالقوة لأن هذا يبطئ الماك.

ما يمسح شي قبل ما توافق، والتنظيف التلقائي مطفي لحد ما تشغله. ما يتصل بالإنترنت وما يطلب كلمة سر الماك.

طريقة البناء بالأعلى، وتحتاج macOS 14 أو أحدث وXcode 26 أو أحدث. القواعد كاملة بملف [LOGIC.md](LOGIC.md). هاي نسخة أولى مجربة على ماك واحد، فراجع القائمة قبل أول تنظيف.

![شاشات الحكيم ببيانات تجريبية](design/app-ar.png)

</div>

## License

[MIT](LICENSE)
