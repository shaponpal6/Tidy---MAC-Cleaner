# Tidy — V2 Master Plan (মাস্টার প্ল্যান)

তারিখ: ২০২৬-১২-২১ · ভিত্তি: কোড পড়া (≈৮.৭k লাইন Swift) + আপনার ম্যাকের **শুধু-পড়া** স্টোরেজ পরিমাপ। কিছু মোছা হয়নি।

---

## ১. বর্তমান অবস্থা (সৎ মূল্যায়ন)

**যা ভালো আছে**
- `swift build` সফল হয় (~১০১ সেকেন্ড, শুধু Sendable warning, error নেই)। README-র "unbuilt" কথাটা এখন আর সত্য নয়। টেস্ট আমি এখনো চালাইনি।
- ইঞ্জিন আলাদা (`TidyCore`), UI আলাদা। সব delete একটাই গেট দিয়ে যায়: `PathValidator` → `Cleaner`। symlink/inode recheck, Locked list, history log, Trash/permanent আলাদা — এটা প্রিমিয়াম অ্যাপের জন্য শক্ত ভিত্তি।
- ~৮৫টা rule, ১২টা ক্যাটাগরি, Large Files, Duplicates, Disk Map, Storage Audit, Apps, Guide, History, menu bar, রিমাইন্ডার।

**কেন উদ্দেশ্য পূরণ হচ্ছে না (মূল কারণ)**

| # | সমস্যা | প্রমাণ |
|---|---|---|
| 1 | **Allowlist-only ডিজাইন।** শুধু আগে থেকে লেখা rule-এর path-ই মোছা যায়। নতুন/অচেনা বড় জিনিস কখনো লিস্টে আসে না। | `PathValidator.checkAllowlist`, `RuleCatalog` |
| 2 | **সিস্টেম-লেভেল জায়গা অ্যাক্সেস নেই।** `/Library`, `/private/var/folders`, `/Library/Updates`, Time Machine snapshot — admin ছাড়া পারে না, আর অ্যাপে কোনো privileged helper নেই। | `PathValidator.systemRoots` সব Locked |
| 3 | **অ্যাপের নিজস্ব বড় ডেটা চেনে না।** যেমন Electron/VM অ্যাপের বড় ফোল্ডার। | আপনার `Application Support/Claude/vm_bundles` = **১১.৩ GB**, `Local` = ৫.৮ GB — কোনো rule নেই |
| 4 | **প্রজেক্ট ফোল্ডার খুব রক্ষণশীল।** `node_modules`/build শুধু ৩০ দিন অব্যবহৃত প্রজেক্টে। | আপনার ডিস্কে `node_modules` ≈ **১৫.৭ GB**, `.next/.venv/target/dist` ≈ **১০.৯ GB** |
| 5 | **Downloads শুধু .dmg/.pkg ইত্যাদি।** বড় ভিডিও, zip, ডুপ্লিকেট (`file (1).mp4`) ধরে না। | আপনার Downloads ৪.৮ GB, প্রায় সবই এই ধরনের |
| 6 | **Docker, Homebrew পুরোনো ভার্সন, Android SDK, Time Machine snapshot, APFS purgeable** — কোনোটার সাপোর্ট নেই। | `/opt` ১৩.৮ GB, `~/Library/Android` ৬ GB, `.gradle` ৭.৫ GB |
| 7 | **স্পিড/অপটিমাইজ/ট্র্যাকিং প্রায় নেই।** README-তে "RAM cleaner, speed boost" ইচ্ছা করে বাদ। শুধু Login Items ও disk footer আছে। | `README.md` "Not included" |
| 8 | আইকন নেই, বান্ডেল ID `local.tidy.Tidy`, notarize/লাইসেন্স/আপডেট নেই — প্রিমিয়াম বিক্রির উপযোগী নয়। | `Info.plist`, `build.sh` |

**আপনার ম্যাকের বাস্তব চিত্র (পরিমাপ)**
- Data ভলিউম **৯৭% ভর্তি**: ২২৮ GB-র মধ্যে ফাঁকা মাত্র **৬.২ GB**।
- Home = ১২৩ GB: `~/Library` ৪৯.৭, `AI-Projects` ৩২.৯ (একা `sanatan-english` ১১ GB), `AI-Python` ১২.২, `.gradle` ৭.২, `AndroidStudioProjects` ৬.৭, `Downloads` ৪.৮, `Local Sites` ৪.৪।
- `~/Library`: Application Support ২৯.৪ (Claude ১২.৭, Local ৫.৮, Google ৩.৫, Docker ২.১), Caches ৭.৭ (Yarn ৪.৩, Google ১.৯), Android ৬.০, Group Containers ৫.৬।
- সিস্টেম-সাইড: `/opt` (Homebrew) ১৩.৮, `/private/var` ৯.১ (`folders` ৪.৮, `vm` ২.০), `/Library/Updates` ১.৮, `/Library` ৫.১।
- অদ্ভুত: `/Users/` এর নিচে ছড়ানো ফাইল/ফোল্ডার (`README.md`, `package.json`, `backup`, `ecommerce`, `Website` ...) — সম্ভবত ভুল জায়গায় তৈরি। Tidy-র উচিত এ ধরনের "stray" জিনিস দেখানো।

> সীমাবদ্ধতা: আমি অ্যাপের আসল স্ক্যান চালাইনি, তাই "বর্তমান অ্যাপ এর মধ্যে কতটা ধরবে" সেটা rule পড়ে অনুমান। প্রথম কাজ (Phase 0) হলো Practice mode-এ আসল স্ক্যান চালিয়ে এই ফাঁক সংখ্যায় মাপা।

---

## ২. নতুন নিরাপত্তা মডেল — "সব মোছার ক্ষমতা, কিন্তু সিদ্ধান্ত সবসময় ইউজারের"

আপনার শর্ত: **কিছুই অটো মুছবে না; সব লিস্টে আসবে; ইউজার বেছে মুছবে।** এটা বজায় রেখে ক্ষমতা বাড়ানোর উপায়:

| Tier | কী | কীভাবে মোছে | নতুন? |
|---|---|---|---|
| Safe | ক্যাশ, লগ — আবার তৈরি হয় | আগের মতো (confirm শিটের পর) | আছে |
| Review | রিকভারেবল কিন্তু ইউজারের দেখা দরকার | Trash | আছে |
| **Explorer** | ইউজারের নিজের যেকোনো ফাইল/ফোল্ডার, Tidy চেনে না | শুধু Trash, প্রতিটা হাতে বাছা, "কেন ঝুঁকিপূর্ণ" দেখায় | **নতুন** |
| **Admin** | `/Library`, `/private/var`, snapshot — অ্যাডমিন লাগে | Privileged helper, প্রতি রানে Touch ID/পাসওয়ার্ড | **নতুন** |
| Guide | নির্দেশনা মাত্র | মোছে না | আছে |
| Locked | কখনো না | কখনো না | আছে |

**Locked থাকবে (আপনার "valid document" শর্ত অনুযায়ী):** সোর্স কোড, `.git`, কী/সার্টিফিকেট, Keychain, `~/.ssh`, Photos/Music/Final Cut লাইব্রেরির ভেতরটা, iCloud-only ফাইল, সিস্টেম সিল করা ভলিউম (SIP ছাড়া কারো পক্ষেই সম্ভব না)।

**Explorer-এ ইউজার-সুরক্ষা:** "শেষ খোলা" তারিখ (Spotlight `kMDItemLastUsedDate`), ফাইলের ধরন, অ্যাপের মালিক, প্রজেক্টের সক্রিয়তা, ঝুঁকি-ব্যাজ (🟢 পুনর্নির্মাণযোগ্য / 🟡 ব্যক্তিগত ডেটা হতে পারে / 🔴 নিশ্চিত হয়ে মুছুন), বড় ডিলিটে টাইপ করে নিশ্চিতকরণ, সবসময় Trash আগে, History থেকে Undo।

---

## ৩. ফিচার রোডম্যাপ

### Phase 0 — স্থিতিশীল করা (১–২ দিন)
1. `Scripts/test.sh` চালানো, ফেল ঠিক করা; Swift 6 Sendable warning পরিষ্কার।
2. Practice mode-এ আপনার ম্যাকে আসল Smart Scan; "কী পেল / কী পেল না" বেসলাইন রিপোর্ট।
3. `.DS_Store` git থেকে বাদ + `.gitignore`; `README copy.md` মুছে ফেলা; README আপডেট (এখন "unbuilt" ভুল)।
4. বান্ডেল ID বদলানো (যেমন `com.<আপনার-ব্র্যান্ড>.tidy`) — পরে বদলালে Full Disk Access রিসেট হয়, তাই এখনই।

### Phase 1 — গভীর ডিসকভারি (মূল কাজ, ২–৩ সপ্তাহ)
- **Space Explorer (নতুন প্রধান পেজ):** পুরো Data ভলিউমের ফোল্ডার-ট্রি/টাইলম্যাপ, সাইজ অনুযায়ী সর্ট, "শেষ খোলা" কলাম, যেকোনো ফোল্ডার ইউজার বেছে Explorer-tier-এ Trash করতে পারবে। বর্তমান DiskMap কেবল দেখায়, মোছে না — এটাকেই বাড়ানো হবে।
- **Unknown App Data finder:** `~/Library/Application Support`/`Containers`/`Group Containers`-এ যেকোনো অ্যাপের >৫০০ MB ফোল্ডার লিস্টে, মালিক-অ্যাপ সহ (আপনার ১১ GB `vm_bundles` এভাবে ধরা পড়বে)। অ্যাপ-নির্দিষ্ট ব্যাখ্যা ("মুছলে অ্যাপ রিসেট হবে")।
- **Project hygiene:** নিষ্ক্রিয়তার থ্রেশোল্ড সেটিংসে (৭/৩০/৯০ দিন বা "যেকোনো"), প্রতি প্রজেক্টের `node_modules/.next/.venv/target/dist/build` একসাথে দেখানো। git repo-তে শুধু `.gitignore`-এ থাকলে — এই নিরাপত্তা নিয়ম থাকবে।
- **Downloads Manager:** বয়স/ধরন/সাইজ ফিল্টার; `name (1).ext` ডুপ্লিকেট; একই নামের zip + ফোল্ডার জোড়া (আপনার `…shorts (1)` ও `.zip`)।
- **Docker/OrbStack/Podman:** ইমেজ/ভলিউম/বিল্ড ক্যাশ পরিমাপ + `docker system prune` নির্দেশনা বা (daemon চালু থাকলে) নিরাপদ prune বাটন।
- **Homebrew:** পুরোনো ভার্সন + `brew cleanup` প্রিভিউ (`brew cleanup -n` দিয়ে কী মুছবে দেখিয়ে তারপর ইউজার নিশ্চিত করলে)।
- **Android/Java টুল:** SDK platform/system-image/emulator ভার্সনভিত্তিক বাছাই, `.gradle/jdks`, `.m2`।
- **Xcode:** পুরোনো simulator runtime (`xcrun simctl runtime`), archives আছে।
- **Time Machine local snapshots ও APFS purgeable:** পরিমাপ + (Phase 2-এ) মোছা।
- **Mail / Messages / Photos / iMessage অ্যাটাচমেন্ট:** আগে শুধু পরিমাপ + Guide; ইউজারের ফাইল তাই Explorer-tier।
- **Browser:** ক্যাশ ছাড়াও "site data" আলাদা Review আইটেম (লগইন/কুকি আলাদা সতর্কতা সহ), Chrome/Brave `Application Support` প্রোফাইল-ভিত্তিক সাইজ।
- **Stray-file detector:** `/Users/` রুটে বা Home-এ ভুল জায়গার ফাইল (যেমন `package.json`, `README.md`)।
- **অন্য ভলিউম ও Trash:** এক্সটার্নাল ড্রাইভের `.Trashes`, `.DS_Store`/`._*` ফাইল (ঐচ্ছিক, Review)।
- **স্ক্যান ইঞ্জিন:** সমান্তরাল স্ক্যান, ইনক্রিমেন্টাল ক্যাশ (প্রতিবার পুরো ডিস্ক না ঘেঁটে), Full Disk Access-এর অভাবে কী মিস হলো তা সংখ্যাসহ।

### Phase 2 — Privileged Helper (২ সপ্তাহ)
- `SMAppService` daemon + XPC; helper শুধু একটা সংকীর্ণ allowlist-এর কাজ করে, নিজেও `PathValidator` চালায়; প্রতি রানে ইউজার অনুমোদন।
- আনলক হবে: `/Library/Caches`, `/Library/Logs`, `/private/var/folders` (পুরোনো), `/Library/Updates`, `tmutil deletelocalsnapshots`, `purge`, পুরোনো simulator runtime, GarageBand/Logic সাউন্ড লাইব্রেরি (README-র Guide-এ যা আছে)।
- **আবশ্যক:** Apple Developer ID সাইনিং + notarization (ad-hoc/self-signed-এ helper নির্ভরযোগ্য নয়)।

### Phase 3 — স্পিড ও অপটিমাইজেশন (সৎ, বাস্তব ফিচার)
> "RAM booster" জাতীয় ফেক ফিচার বানাব না — macOS-এ এগুলো সাধারণত উল্টো ধীর করে। যা সত্যিই কাজ করে:
- **Startup Manager:** Login Items, Background Items, LaunchAgents/Daemons (ব্যবহারকারী ও সিস্টেম) — চালু/বন্ধ, কোনটা কত সময়/মেমরি নেয়।
- **Memory/CPU/Energy:** মেমরি প্রেশার, swap, শীর্ষ প্রসেস, "এই অ্যাপ কেন ভারী" ব্যাখ্যা + ইউজারের নিশ্চিতিতে Quit।
- **Maintenance (ইউজার-ট্রিগার):** DNS flush, Spotlight রিইনডেক্স, Launch Services রিবিল্ড, Quick Look/Icon cache রিসেট, Mail রিইনডেক্স — প্রতিটার পাশে "কখন কাজে লাগে"।
- **Privacy cleaner:** Recent items, quarantine log, ব্রাউজার ইতিহাস — আলাদা, ডিফল্টে বন্ধ।
- **Uninstaller উন্নত:** Apps পেজে অবশিষ্ট ফাইলসহ সম্পূর্ণ আনইনস্টল (আছে, ধারাবাহিক করা)।
- **Disk health:** SMART, APFS ফ্রি/purgeable ব্যাখ্যা।

### Phase 4 — ট্র্যাকিং ও মনিটরিং
- মেনুবারে লাইভ: ফাঁকা জায়গা, CPU, RAM, নেটওয়ার্ক, ব্যাটারি, তাপমাত্রা।
- **Growth tracker:** প্রতি সপ্তাহের স্ন্যাপশট → "গত ৭ দিনে কোন ফোল্ডার কত বাড়ল" (আপনার ডিস্ক ৯৭% কেন হলো তা এটাই বলে দেবে)।
- নোটিফিকেশন-মাত্র সতর্কতা (ফাঁকা < X GB), কখনো অটো-ক্লিন নয়।
- হিস্টরি গ্রাফ, রিপোর্ট এক্সপোর্ট (CSV/PDF)।

### Phase 5 — প্রিমিয়াম পণ্য হিসেবে প্রস্তুত করা
- **আইকন:** (নিচে দেখুন)।
- **ডিস্ট্রিবিউশন:** Mac App Store **সম্ভব না** (sandbox-এ ক্লিনার চলে না) → Developer ID + notarization + DMG, আপডেট Sparkle দিয়ে।
- **লাইসেন্স/পেমেন্ট:** Paddle / Lemon Squeezy / Gumroad কী; ফ্রি ট্রায়াল (স্ক্যান ফ্রি, ক্লিন সীমিত)।
- অনবোর্ডিং, বাংলা + ইংরেজি লোকালাইজেশন, অ্যাক্সেসিবিলিটি, ক্র্যাশ/আপডেট চ্যানেল, ওয়েবসাইট।
- CI: build + test + notarize (এখন `.github/workflows/build.yml` আছে)।
- টেস্ট: আসল-হোম নয়, ফেক-হোমে প্রতিটি নতুন rule-এর টেস্ট (বর্তমান প্যাটার্ন বজায়)।

---

## ৪. আইকন

- **বিকল্প A (আমি বানাই):** CoreGraphics/SVG থেকে ১০২৪×১০২৪ আইকন (নরম গ্রেডিয়েন্ট, ঝাড়ু/স্পার্কল মোটিফ, macOS 26 Liquid Glass ধাঁচের), `iconutil` দিয়ে `AppIcon.icns`; `build.sh` সেটা বান্ডেলে কপি করে আর `Info.plist`-এ `CFBundleIconFile` বসায়।
- **বিকল্প B (আপনার আইকন):** একটা ১০২৪×১০২৪ PNG দিন — আমি সব সাইজ বানিয়ে সেট করব।
- অনলাইন থেকে "ফ্রি" আইকন আনা এড়ানোই ভালো: লাইসেন্স ও ট্রেডমার্ক ঝুঁকি থাকে, বিশেষত বিক্রির অ্যাপে।

---

## ৫. আপনার সিদ্ধান্ত লাগবে

1. **Explorer tier:** কি যেকোনো ইউজার-ফাইল Trash-এ পাঠানোর অনুমতি দেবে (আমার সুপারিশ: হ্যাঁ, শুধু Trash, শুধু হাতে-বাছা)?
2. **Developer ID** (Apple Developer Program, ~$99/বছর) আছে? Phase 2 ও বিক্রির জন্য আবশ্যক।
3. **আইকন:** A (আমি বানাই) নাকি B (আপনি দেবেন)?
4. **অ্যাপের নাম/ব্র্যান্ড:** "Tidy" কি চূড়ান্ত? (বান্ডেল ID ও আইকন এর ওপর নির্ভর করে; নামটা অন্যদের ট্রেডমার্কে পড়তে পারে, বিক্রির আগে যাচাই দরকার।)
5. **শুরুর ক্রম:** Phase 0 → Phase 1 (Space Explorer + Unknown App Data + Project hygiene) আগে — আমার সুপারিশ, কারণ আপনার ডিস্কের বড় অংশ (≈৬০–৭০ GB) এখানেই।

---

## ৬. প্রাথমিক সম্ভাব্য সাশ্রয় (আপনার ম্যাকে, অনুমান — আসল স্ক্যানে মাপা হবে)

| উৎস | ≈ আকার | কোন Phase |
|---|---|---|
| `node_modules` (সব প্রজেক্ট) | ১৫.৭ GB | 1 |
| `.next/.venv/target/dist` | ১০.৯ GB | 1 |
| Claude `vm_bundles` + অন্য অ্যাপ ডেটা | ১২+ GB | 1 |
| `.gradle` + Yarn + অন্যান্য ক্যাশ | ১২ GB | আছে/1 |
| Android SDK পুরোনো ভার্সন | ≤৬ GB | 1 |
| Downloads | ≤৪.৮ GB | 1 |
| Homebrew / `/opt` | ≤১৩.৮ GB (সব নয়) | 1 |
| `/private/var/folders`, `/Library/Updates` | ≈ ৬.৫ GB | 2 |

কিছু আইটেম পরস্পর ওভারল্যাপ করে, তাই যোগফল ধরবেন না। এটা প্রকৃত ফ্রি হওয়া জায়গার গ্যারান্টি নয়।

---

## ৭. অগ্রগতি

**Phase 0 — শেষ।** আইকন, পারমিশন ব্যানার, git/README পরিষ্কার। টেস্ট চালানো বাকি (Xcode লাগবে)।

**Phase 1 — প্রথম ভাগ শেষ (২০২৬-১২-২১):**
- Space Explorer (আগের Disk Map): যেকোনো ফোল্ডার বেছে Trash-এ পাঠানো, Home/Library/Whole Disk শর্টকাট। নতুন `.explorer` context: `~/Library`-র ভেতরের অ্যাপ ফোল্ডার ঠিক আছে; `~/Library` বা `Application Support` পুরোটা, Keychains, Preferences, Mail, Apple ডেটা, git প্রজেক্ট, সোর্স কোড, কী প্রত্যাখ্যাত।
- App Data: `~/Library`-র ১০০ MB+ অ্যাপ ফোল্ডার, মালিক-অ্যাপ সহ।
- Downloads Manager: `(1)` কপি, extract-করা zip, ইনস্টলার, ৩ মাসের পুরোনো, হিন্ট সহ।
- Project hygiene: Home-এর সব ফোল্ডারে প্রজেক্ট খোঁজে (আগে শুধু `Developer`, `Projects` ইত্যাদি নামে খুঁজত, তাই `AI-Projects` ধরা পড়েনি); নিষ্ক্রিয়তার সীমা Settings-এ (যেকোনো/৭/৩০/৯০ দিন)।

**Phase 1 — শেষ (২০২৬-১২-২১):** "Dev Tools & Extras" পেজ:
- Android SDK/NDK/build-tools/platform ও Gradle ভার্সন তালিকা, সর্বশেষটি চিহ্নিত, পুরোনোগুলো বেছে Trash।
- Homebrew (`cleanup`, `autoremove`) ও Docker (`system prune`, `builder prune`) — স্থির কমান্ড, আগে Preview, তারপর নিশ্চিত করলে Run; Practice mode-এ চলে না।
- Time Machine local snapshot তালিকা (মোছা Phase 2, admin লাগে)।
- Stray-file detector: `/Users` রুটে ও Home-এ ছড়ানো ফাইল। `/Users` রুটেরগুলো শুধু দেখানো (Finder-এ)।

**Phase 2 — শেষ (২০২৬-১২-২১), পরিবর্তিত পদ্ধতিতে:** Developer ID ছাড়া SMAppService helper নির্ভরযোগ্য নয়, তাই "System (Admin)" পেজ বানানো হয়েছে `NSAppleScript ... with administrator privileges` দিয়ে। প্রতিবার macOS নিজেই পাসওয়ার্ড/Touch ID চায়; Tidy কোনো অ্যাডমিন অধিকার ধরে রাখে না। শুধু `/Library/Caches`, `/Library/Logs`, `/Library/Updates`, `/private/var/log`-এর সরাসরি সন্তান (Apple-এর নিজের ফাইল বাদ), Time Machine snapshot ও `purge`। ফাইল মোছার আগে inode মিলিয়ে দেখা হয়। বিক্রির সংস্করণে Developer ID পেলে SMAppService helper-এ আপগ্রেড করা যাবে।

**Phase 3 — শেষ (২০২৬-১২-২১):** নতুন "Performance" পেজ: লাইভ মেমরি (চাপ, compressed, swap) ও CPU, সবচেয়ে বেশি মেমরি/CPU খাওয়া অ্যাপ ("Quit…" স্বাভাবিক quit অনুরোধ, জোর করে নয়), Startup Manager (নিজের launch agent বন্ধ/চালু, কিছু মোছে না), ডিস্ক SMART অবস্থা, এবং নির্দিষ্ট সমস্যার Maintenance (Quick Look, Open With, Dock, Finder, DNS, Spotlight; শেষ দুটো পাসওয়ার্ড চায়)। ইচ্ছা করেই "RAM booster" নেই, কারণ macOS নিজেই মেমরি সামলায়।

**Phase 4 — শেষ (২০২৬-১২-২১):** মেনু বারে লাইভ মেমরি/CPU ("M 72% C 31%", বন্ধ করা যায়), নতুন "Monitor" পেজ: ৩০ দিনের ফ্রি-স্পেস গ্রাফ, "What grew" (হোম ও Library-র ফোল্ডার দিনে একবার মেপে প্রথম মাপের সাথে তুলনা, ৩০টি স্ন্যাপশট), এবং শুধু-নোটিফিকেশন সতর্কতা (মেমরি চাপ ~১০ মিনিট, ১ দিনে ৫ GB ফ্রি কমা, গরম ম্যাক, ৩ সপ্তাহ রিস্টার্ট নেই; একই সতর্কতা ১২ ঘণ্টায় একবার)। কোনো সতর্কতা কিছু বন্ধ বা মোছে না।

**Phase 5 — আংশিক (২০২৬-১২-২১), যা Developer ID ছাড়া করা যায়:** অফলাইন Ed25519 লাইসেন্স সিস্টেম (`tidy-license` টুল, Settings-এ License/About, ১৪ দিনের ট্রায়াল; **enforcement ইচ্ছা করে বন্ধ**), `Scripts/release.sh` (DMG যাচাই হয়েছে; sign + notarize Developer ID পেলে চলবে), `docs/PRIVACY.md`, `docs/RELEASE_CHECKLIST.md`। বাকি: Developer ID, আইকন থেকে Apple লোগো, নামের ট্রেডমার্ক, ট্রায়ালের নিয়ম, পেমেন্ট প্ল্যাটফর্ম, বাংলা লোকালাইজেশন, Sparkle, Xcode-এ টেস্ট।

**লাইসেন্স গেট চালু (২০২৬-১২-২১):** ১৪ দিন ট্রায়াল; শেষে স্ক্যান ফ্রি, সব মোছা লক (`CleanGate`, `Cleaner`-এর ভেতরে + Admin ও Dev Tools রান)। Practice mode ও Restore ফ্রি। উপরে ব্যানার, Settings-এ key বসানো।

**UI সহজ ও সুন্দর করা (২০২৬-১২-২২):** `PlainLanguage` স্তর (ইঞ্জিনের নাম অপরিবর্তিত, পর্দায় সহজ ভাষা: "Website libraries — প্রজেক্ট", "Antigravity temporary files" ইত্যাদি), সাইডবার/ক্যাটাগরির সহজ নাম, রঙিন আইকন-টাইল, নতুন Overview (বড় স্বাস্থ্য-কার্ড + "কী করতে চান?" টাইল), Smart Clean-এর নতুন সারি (টাইল + সহজ নাম + এক লাইনের কারণ + সাইজ), "Safe to remove / Check first" ব্যাজ।

**Regular / Advanced Scan, Big Files libraries, UI fixes (২০২৬-১২-২২):** `ScanMode` (Regular = শুধু ক্যাশ/লগ/টেম্প, Safe আগে থেকে টিক; Advanced = নতুন `DeepCacheRule` সহ গভীর খোঁজ + build output + leftovers, কিছুই টিক নয়, একটা একটা করে বাছাই)। চলমান অ্যাপের ফাইল আটকানো থাকে, "Quit" বা বন্ধ করার নির্দেশ দেখায় (Java/Gradle-এর জন্য আলাদা বার্তা)। Big Files এখন প্রজেক্টের নিজের ফাইল দেখায় না, শুধু node_modules/.venv/Pods/.next ইত্যাদি। Trends: একই দিনেও তুলনা। নতুন EmptyStateView (বোতাম ভেতরে), Performance পেজ নতুন ডিজাইন।
