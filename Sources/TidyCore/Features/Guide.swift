import Foundation

/// Text in both Guide languages. Commands and folder names stay English.
public struct LocalizedText: Sendable, Hashable {
    public let en: String
    public let bn: String
    public init(_ en: String, bn: String) { self.en = en; self.bn = bn }
    public func text(_ language: GuideLanguage) -> String { language == .bengali ? bn : en }
}

/// Something Tidy detects and sizes but never deletes itself.
public struct GuideEntry: Identifiable, Sendable {
    public let id: String
    public let symbol: String
    public let title: LocalizedText
    public let why: LocalizedText            // why Tidy does not do it
    public let steps: [LocalizedText]
    public let commands: [String]            // shown for copying, never run
    /// Where to measure (absolute paths or "~/..."). Empty: size unknown.
    public let measurePaths: [String]
    public let settingsURL: URL?
    public let isBasic: Bool                 // part of the Stage 1 basic Guide
}

public struct GuideFinding: Identifiable, Sendable {
    public var id: String { entry.id }
    public let entry: GuideEntry
    /// nil when Tidy cannot measure it (for example Time Machine snapshots).
    public let bytes: Int64?
    public let present: Bool
}

public enum GuideCatalog {
    public static let entries: [GuideEntry] = [
        GuideEntry(
            id: "timeMachineSnapshots", symbol: "clock.arrow.circlepath",
            title: LocalizedText("Time Machine local snapshots", bn: "Time Machine লোকাল স্ন্যাপশট"),
            why: LocalizedText("Removing snapshots needs an administrator password, which Tidy never asks for. macOS also removes them by itself when space runs low.",
                               bn: "স্ন্যাপশট মুছতে অ্যাডমিন পাসওয়ার্ড লাগে, যা Tidy কখনো চায় না। জায়গা কমে গেলে macOS নিজেও এগুলো মুছে দেয়।"),
            steps: [
                LocalizedText("Open Terminal and list the snapshots.", bn: "Terminal খুলে স্ন্যাপশটের তালিকা দেখো।"),
                LocalizedText("Delete one by its date, the part after \"com.apple.TimeMachine.\".", bn: "তারিখ দিয়ে একটা একটা করে মোছো। নামের \"com.apple.TimeMachine.\" অংশের পরের তারিখটা লাগবে।")
            ],
            commands: ["tmutil listlocalsnapshots /", "sudo tmutil deletelocalsnapshots <date>"],
            measurePaths: [], settingsURL: nil, isBasic: true),
        GuideEntry(
            id: "docker", symbol: "shippingbox",
            title: LocalizedText("Docker", bn: "Docker"),
            why: LocalizedText("Docker's disk image holds your containers, images and volumes. Only Docker knows which ones you still need.",
                               bn: "Docker-এর ডিস্ক ইমেজে তোমার কনটেইনার, ইমেজ আর ভলিউম থাকে। কোনটা এখনো দরকার, সেটা শুধু Docker জানে।"),
            steps: [
                LocalizedText("See what uses space.", bn: "কী কত জায়গা নিচ্ছে দেখো।"),
                LocalizedText("Remove stopped containers, unused networks, dangling images and build cache.", bn: "বন্ধ কনটেইনার, অব্যবহৃত নেটওয়ার্ক, ঝুলে থাকা ইমেজ আর বিল্ড ক্যাশ মোছো।"),
                LocalizedText("Check volumes separately: they can hold databases.", bn: "ভলিউম আলাদা করে দেখো, এতে ডেটাবেস থাকতে পারে।")
            ],
            commands: ["docker system df", "docker system prune", "docker volume ls"],
            measurePaths: ["~/Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw",
                           "~/Library/Containers/com.docker.docker/Data/vms/0/data/Docker.qcow2"],
            settingsURL: nil, isBasic: true),
        GuideEntry(
            id: "iosBackups", symbol: "iphone",
            title: LocalizedText("iPhone and iPad backups", bn: "iPhone ও iPad ব্যাকআপ"),
            why: LocalizedText("A backup may be the only copy of a device's data.", bn: "একটা ব্যাকআপই হয়তো কোনো ডিভাইসের ডেটার একমাত্র কপি।"),
            steps: [
                LocalizedText("Connect the device or open Finder.", bn: "ডিভাইস কানেক্ট করো বা Finder খোলো।"),
                LocalizedText("Select the device in the sidebar, then Manage Backups.", bn: "সাইডবারে ডিভাইস বেছে Manage Backups-এ যাও।"),
                LocalizedText("Delete backups of devices you no longer have.", bn: "যে ডিভাইস আর নেই, তার ব্যাকআপ মোছো।")
            ],
            commands: [], measurePaths: ["~/Library/Application Support/MobileSync/Backup"],
            settingsURL: nil, isBasic: true),
        GuideEntry(
            id: "photos", symbol: "photo.stack",
            title: LocalizedText("Photos library", bn: "Photos লাইব্রেরি"),
            why: LocalizedText("Editing the inside of a Photos library can damage it. Photos must manage its own files.",
                               bn: "Photos লাইব্রেরির ভেতরে হাত দিলে লাইব্রেরি নষ্ট হতে পারে। ফাইলগুলো Photos নিজেই সামলাবে।"),
            steps: [
                LocalizedText("In Photos, open Recently Deleted and delete all.", bn: "Photos-এ Recently Deleted খুলে সব মুছে দাও।"),
                LocalizedText("Photos → Settings → iCloud → Optimize Mac Storage keeps small copies on the Mac.", bn: "Photos → Settings → iCloud → Optimize Mac Storage চালু করলে Mac-এ ছোট কপি থাকবে।")
            ],
            commands: [], measurePaths: ["~/Pictures/Photos Library.photoslibrary"],
            settingsURL: nil, isBasic: true),
        GuideEntry(
            id: "mailMessages", symbol: "envelope",
            title: LocalizedText("Mail and Messages attachments", bn: "Mail ও Messages অ্যাটাচমেন্ট"),
            why: LocalizedText("Attachments belong to your conversations. macOS can show and remove them safely.",
                               bn: "অ্যাটাচমেন্টগুলো তোমার কথোপকথনের অংশ। macOS নিজেই এগুলো নিরাপদে দেখাতে ও মুছতে পারে।"),
            steps: [
                LocalizedText("Open System Settings → General → Storage.", bn: "System Settings → General → Storage খোলো।"),
                LocalizedText("Click the info button next to Messages or Mail and review large attachments.", bn: "Messages বা Mail-এর পাশের info বাটনে ক্লিক করে বড় অ্যাটাচমেন্টগুলো দেখো।")
            ],
            commands: [], measurePaths: ["~/Library/Messages/Attachments", "~/Library/Mail"],
            settingsURL: URL(string: "x-apple.systempreferences:com.apple.settings.Storage"), isBasic: true),
        GuideEntry(
            id: "finalCutLibraries", symbol: "film.stack",
            title: LocalizedText("Final Cut generated files", bn: "Final Cut-এর তৈরি করা ফাইল"),
            why: LocalizedText("Render and proxy files inside a library must be removed by Final Cut, so the library stays intact.",
                               bn: "লাইব্রেরির ভেতরের render আর proxy ফাইল Final Cut দিয়েই মুছতে হবে, তাহলে লাইব্রেরি ঠিক থাকবে।"),
            steps: [
                LocalizedText("Open the library in Final Cut Pro and select it in the sidebar.", bn: "Final Cut Pro-তে লাইব্রেরি খুলে সাইডবারে সেটা বেছে নাও।"),
                LocalizedText("Choose File → Delete Generated Library Files.", bn: "File → Delete Generated Library Files বেছে নাও।"),
                LocalizedText("Tick render files, and proxies you do not need.", bn: "Render ফাইল আর দরকার নেই এমন proxy-তে টিক দাও।")
            ],
            commands: [], measurePaths: [], settingsURL: nil, isBasic: false),
        GuideEntry(
            id: "swapSleep", symbol: "memorychip",
            title: LocalizedText("Swap and sleep image", bn: "Swap ও sleep image"),
            why: LocalizedText("macOS uses these files while it runs. Deleting them by hand can crash the Mac.",
                               bn: "Mac চলার সময় macOS এই ফাইলগুলো ব্যবহার করে। হাতে মুছলে Mac ক্র্যাশ করতে পারে।"),
            steps: [
                LocalizedText("Never delete them by hand.", bn: "কখনো হাতে মুছবে না।"),
                LocalizedText("Restart the Mac: swap files are cleared on restart.", bn: "Mac রিস্টার্ট করো, রিস্টার্টে swap ফাইল খালি হয়ে যায়।")
            ],
            commands: ["sysctl vm.swapusage"], measurePaths: ["/System/Volumes/VM"], settingsURL: nil, isBasic: true),
        GuideEntry(
            id: "systemData", symbol: "internaldrive",
            title: LocalizedText("\"System Data\" and /Library caches", bn: "\"System Data\" ও /Library ক্যাশ"),
            why: LocalizedText("System Data mixes snapshots, swap, system caches and app data that only macOS should manage. /Library needs an administrator password.",
                               bn: "System Data-তে স্ন্যাপশট, swap, সিস্টেম ক্যাশ আর অ্যাপের ডেটা মিশে থাকে, যা শুধু macOS সামলাবে। /Library-তে হাত দিতে অ্যাডমিন পাসওয়ার্ড লাগে।"),
            steps: [
                LocalizedText("Delete Time Machine snapshots (see above) and restart.", bn: "Time Machine স্ন্যাপশট মোছো (উপরে দেখো), তারপর রিস্টার্ট করো।"),
                LocalizedText("Clean Docker, simulators and backups with the entries above.", bn: "উপরের নির্দেশনা দিয়ে Docker, simulator আর ব্যাকআপ পরিষ্কার করো।"),
                LocalizedText("Check System Settings → General → Storage for each category.", bn: "System Settings → General → Storage-এ প্রতিটা ক্যাটাগরি দেখো।")
            ],
            commands: ["du -sh /Library/Caches 2>/dev/null"], measurePaths: ["/Library/Caches"],
            settingsURL: URL(string: "x-apple.systempreferences:com.apple.settings.Storage"), isBasic: true),
        GuideEntry(
            id: "simRuntimes", symbol: "iphone.gen3",
            title: LocalizedText("Old simulator runtimes", bn: "পুরোনো simulator runtime"),
            why: LocalizedText("Runtimes are system disk images that Xcode manages; removing them needs Xcode's own tool.",
                               bn: "Runtime হলো Xcode-এর সামলানো সিস্টেম ডিস্ক ইমেজ, মুছতে Xcode-এর নিজের টুল লাগে।"),
            steps: [
                LocalizedText("List installed runtimes.", bn: "ইনস্টল করা runtime-এর তালিকা দেখো।"),
                LocalizedText("Delete the ones you no longer test on, or use Xcode → Settings → Components.", bn: "যেগুলোতে আর টেস্ট করো না সেগুলো মোছো, বা Xcode → Settings → Components ব্যবহার করো।")
            ],
            commands: ["xcrun simctl runtime list", "xcrun simctl runtime delete <identifier>", "xcrun simctl delete unavailable"],
            measurePaths: ["/Library/Developer/CoreSimulator/Volumes"], settingsURL: nil, isBasic: false),
        GuideEntry(
            id: "claudeWorktrees", symbol: "arrow.triangle.branch",
            title: LocalizedText("Claude and git worktrees", bn: "Claude ও git worktree"),
            why: LocalizedText("A worktree is a git checkout and may hold work that is not committed. Source code and .git are Locked in Tidy.",
                               bn: "Worktree হলো git checkout, এতে commit না করা কাজ থাকতে পারে। Tidy-তে সোর্স কোড আর .git Locked।"),
            steps: [
                LocalizedText("In the project, list worktrees.", bn: "প্রজেক্টে worktree-এর তালিকা দেখো।"),
                LocalizedText("Commit or discard the work, then remove the worktree with git.", bn: "কাজ commit বা বাদ দিয়ে git দিয়ে worktree সরাও।")
            ],
            commands: ["git worktree list", "git worktree remove <path>", "git worktree prune"],
            measurePaths: ["~/.claude/worktrees"], settingsURL: nil, isBasic: false),
        GuideEntry(
            id: "soundLibraries", symbol: "music.note.list",
            title: LocalizedText("GarageBand and Logic sound libraries", bn: "GarageBand ও Logic সাউন্ড লাইব্রেরি"),
            why: LocalizedText("Sound libraries live in /Library and are managed by the apps themselves.",
                               bn: "সাউন্ড লাইব্রেরি /Library-তে থাকে আর অ্যাপগুলো নিজেরাই সেগুলো সামলায়।"),
            steps: [
                LocalizedText("Logic Pro → Sound Library → Open Sound Library Manager.", bn: "Logic Pro → Sound Library → Open Sound Library Manager।"),
                LocalizedText("Untick packs you do not use and remove them.", bn: "যে প্যাক ব্যবহার করো না সেগুলোর টিক তুলে দিয়ে সরাও।")
            ],
            commands: [], measurePaths: ["/Library/Application Support/GarageBand", "/Library/Application Support/Logic",
                                         "/Library/Audio/Apple Loops"],
            settingsURL: nil, isBasic: false),
        GuideEntry(
            id: "languageFiles", symbol: "character.bubble",
            title: LocalizedText("Extra app languages", bn: "অ্যাপের বাড়তি ভাষা"),
            why: LocalizedText("Some cleaners delete the language files inside apps. That breaks the app's signature, so macOS can refuse to open it or block its updates. Tidy never does this.",
                               bn: "কিছু ক্লিনার অ্যাপের ভেতরের ভাষার ফাইল মুছে দেয়। এতে অ্যাপের সিগনেচার ভেঙে যায়, ফলে macOS অ্যাপটা খুলতে বা আপডেট করতে না-ও দিতে পারে। Tidy এটা কখনো করে না।"),
            steps: [
                LocalizedText("Leave language files alone. They are small compared to caches and backups.", bn: "ভাষার ফাইলে হাত দিও না। ক্যাশ আর ব্যাকআপের তুলনায় এগুলো খুব ছোট।"),
                LocalizedText("To free real space, remove apps you no longer use from the Apps page.", bn: "সত্যিকারের জায়গা খালি করতে Apps পাতা থেকে যে অ্যাপ আর লাগে না সেগুলো সরাও।")
            ],
            commands: [],
            measurePaths: [], settingsURL: nil, isBasic: false),
        GuideEntry(
            id: "localAIModels", symbol: "cpu",
            title: LocalizedText("Local AI models", bn: "লোকাল AI মডেল"),
            why: LocalizedText("Downloaded AI models can take tens of gigabytes. They are your downloads, not caches, so Tidy only measures them.",
                               bn: "ডাউনলোড করা AI মডেল কয়েক দশ GB জায়গা নিতে পারে। এগুলো তোমার ডাউনলোড, ক্যাশ না, তাই Tidy শুধু মেপে দেখায়।"),
            steps: [
                LocalizedText("List the models and remove the ones you no longer use, from the tool itself.", bn: "মডেলের তালিকা দেখো, আর যেগুলো আর লাগে না সেগুলো ওই টুল দিয়েই মোছো।")
            ],
            commands: ["ollama list", "ollama rm <model>", "huggingface-cli scan-cache"],
            measurePaths: ["~/.ollama/models", "~/.cache/huggingface", "~/.lmstudio/models"],
            settingsURL: nil, isBasic: false)
    ]

    public static func entries(basicOnly: Bool) -> [GuideEntry] {
        basicOnly ? entries.filter(\.isBasic) : entries
    }

    /// Measures each entry. Reads sizes only; runs no command.
    public static func detect(env: TidyEnvironment) async -> [GuideFinding] {
        var findings: [GuideFinding] = []
        for entry in entries {
            var total: Int64 = 0
            var present = false
            for raw in entry.measurePaths {
                let url = raw.hasPrefix("~/") ? env.homePath(String(raw.dropFirst(2))) : URL(fileURLWithPath: raw)
                guard FileManager.default.fileExists(atPath: url.path) else { continue }
                present = true
                total += FileSizer.measure(url).bytes
            }
            findings.append(GuideFinding(entry: entry, bytes: entry.measurePaths.isEmpty ? nil : total,
                                         present: entry.measurePaths.isEmpty || present))
        }
        return findings
    }
}
