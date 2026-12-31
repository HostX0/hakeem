# Hakeem · الحكيم

A small menu bar app that keeps a developer's Mac from filling up. It removes files that come back by themselves, such as build output and tool caches, lets identical files share one copy, and leaves alone whatever is in use.

[العربية](#العربية)

![Hakeem's pages, with sample data](design/app-en.png)

## What it does

- **Decides on its own.** Turn on one switch and it looks after the Mac every 10 minutes, 30 minutes, hour or 6 hours. It starts with what frees the most and will be missed the least, and stops as soon as the disk is comfortable.
- **Stays out of the way.** It waits while the Mac is busy or the battery is low, and checks less often when there is nothing to do.
- **Learns.** A cache or build folder that keeps coming back after cleaning is in use, so it is left alone for longer each time.
- **Joins identical files.** Once a day it finds files of 256 KB or more in your project folders that hold exactly the same bytes and lets them share one place on the disk (APFS clones). Nothing is removed: every file keeps its name, dates and contents, and can be changed on its own. Files are compared byte by byte first, and files changed in the last day, files in use and databases are left out.
- **Looks ahead.** It follows the pace at which the disk fills up, tells you how many days are left, and starts earlier when there are only a few.
- **Shows real numbers.** Files copied on APFS share their data, so deleting one copy may free nothing. Hakeem counts only what you would really get back, and points out large folders whose data is shared.
- **Leaves the big calls to you.** Old downloads, very large files forgotten in your projects, an Android emulator, or idle apps holding memory are listed with their size and a reason. Files you approve go to the Trash.
- **Is honest about memory.** It does not "free" RAM by force, which only slows a Mac down. Under memory pressure it stops forgotten Gradle and Kotlin helpers, and closes design, photo, document and game apps that have had no window and nothing to do for three hours. For other apps it only makes a suggestion.

Nothing is removed until you agree, and automatic cleaning is off until you turn it on.

## What it can remove

`node_modules`, `Pods`, `.dart_tool`, `.next`, `.turbo`, .NET `bin` and `obj`, Cargo `target`, SwiftPM `.build`, Android and Flutter build steps (never the finished apps in `outputs`), Flutter's test cache, Xcode DerivedData with its intermediates and package checkouts, leftover Xcode and Flutter temporary folders, throwaway Chrome profiles that browser tests leave in temporary folders, and the caches of Gradle, npm, Yarn, NuGet, Dart, uv, CocoaPods, SwiftPM, Go, pip and Homebrew. Browser caches go only while the browser is closed; history, passwords and open tabs are not part of them.

One option is off until you turn it on, because what it removes does not come back: **old app archives** (`.xcarchive`) older than two weeks. The newest archive of every app stays, and so does the newest one that was sent out.

A project folder is removed only when all of this is true, and it is checked again right before removal:

1. The project file that rebuilds it is next to it, with a lockfile for packages.
2. In a Git repository, it is ignored and holds no tracked file.
3. No running program has it open, and the project has been idle long enough.
4. It is not a link, not in a cloud folder, and holds no databases, keys or similar files.

If a check cannot be completed, the folder stays. [LOGIC.md](LOGIC.md) has the full rules, in Arabic.

## Privacy

No network access, no telemetry, no administrator password. Its log stays in `~/Library/Application Support/Hakeem`.

## Install

Download the zip from [the latest release](https://github.com/HostX0/hakeem/releases/latest), open it, and move Hakeem to your Applications folder. It needs macOS 14 or later, and is signed and notarized by Apple.

Hakeem is not on the Mac App Store. Apps there run in a sandbox that hides which files other programs have open, and Hakeem does not remove anything without that check.

## Build it

You need macOS 14 or later and Xcode 26 or later.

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

Version 0.2, an early release. It has been used on one Apple silicon Mac with macOS 27. macOS 14 and 15 and Intel Macs are untested. Look through the list before your first cleaning, and keep backups as you always should.

## العربية

<div dir="rtl">

برنامج صغير بالشريط العلوي يمنع الماك من الامتلاء. يمسح الملفات الي ترجع وحدها، مثل ملفات البناء وكاش أدوات البرمجة، وبس إذا ماكو شي يستعملها.

- **يقرر وحده:** تشغل مفتاح واحد، ويفحص كل 10 دقائق، نصف ساعة، ساعة، أو 6 ساعات. يبدي بالي يوفر أكثر وما تحس بيه، ويوقف لما توصل المساحة لحد مريح.
- **ما يزاحمك:** ينتظر إذا الماك مشغول أو البطارية قليلة.
- **يتعلم:** الكاش الي يرجع كل مرة معناه مستعمل، فيتركه فترة أطول.
- **يضم المكرر:** مرة باليوم يخلي الملفات المتطابقة تماماً تتشارك نفس المكان بالقرص، بدون ما يمسح أي ملف أو يغير اسمه وتاريخه.
- **الأرشيفات القديمة (اختياري):** يمسح أرشيف التطبيق إذا عمره أكثر من أسبوعين وأكو أحدث منه. هذا المسح نهائي، فالخيار مطفي لحد ما تشغله.
- **يتوقع:** يحسب سرعة امتلاء القرص، ويكلك كم يوم باقي، ويبدي أبكر إذا الوقت قليل.
- **أرقام حقيقية:** يحسب بس المساحة الي ترجع فعلاً، ويراويك المجلدات الكبيرة الي بياناتها مشتركة ويا نسخة ثانية.
- **القرارات الكبيرة إلك:** التنزيلات القديمة والملفات الكبيرة المنسية والمحاكي والبرامج المتروكة تطلع بقائمة ويا الحجم والسبب، والملفات الي توافق عليها تروح للسلة.
- **صادق بالرام:** ما يفرغها بالقوة لأن هذا يبطئ الماك. إذا صار ضغط، يسد برامج التصميم والصور والمستندات والألعاب الي بلا نافذة وما اشتغلت من 3 ساعات.

ما يمسح شي قبل ما توافق، والتنظيف التلقائي مطفي لحد ما تشغله. ما يتصل بالإنترنت وما يطلب كلمة سر الماك.

**التنصيب:** نزل الملف من [آخر إصدار](https://github.com/HostX0/hakeem/releases/latest)، افتحه، وانقل الحكيم لمجلد التطبيقات. يحتاج macOS 14 أو أحدث، وموقع وموثق من Apple. إذا تريد تبنيه بنفسك، الطريقة بالأعلى وتحتاج Xcode 26 أو أحدث. القواعد كاملة بملف [LOGIC.md](LOGIC.md). هاي نسخة أولى مجربة على ماك واحد، فراجع القائمة قبل أول تنظيف.

![شاشات الحكيم ببيانات تجريبية](design/app-ar.png)

</div>

## License

[MIT](LICENSE)
