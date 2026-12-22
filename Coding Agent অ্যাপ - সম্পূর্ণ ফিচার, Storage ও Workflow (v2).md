# DoDroide — ফোনের Coding Agent: Master ফিচার, Storage ও Workflow গাইড (v2.2)

২২ ডিসেম্বর ২০২৬ · v2.2 হালনাগাদ: browser subagent প্রধান প্রায়োরিটি + পূর্ণাঙ্গ টার্মিনাল · সিদ্ধান্তগুলো চূড়ান্ত (নিচের টেবিল) · এই ফাইলটি মূল রেফারেন্স

## এই ডকুমেন্ট কী

আগের দুই ফাইল — **"ফোনের Coding Agent দুই মোডের ফিচার ও Workflow"** ও **"Coding Agent অ্যাপের UI UX প্ল্যান ও Stitch Prompt"** — অপরিবর্তিত থাকবে। এই ফাইল সেগুলোর উপরে বসে সবকিছু এক জায়গায় ধরে:

1. **Storage কাঠামো** — অ্যাপের নামে একটি ফোল্ডার, তার ভেতরে প্রজেক্ট ফোল্ডার, সব ফাইল সেই অনুযায়ী
2. **Config ব্যবস্থা** — config ফাইল অ্যাপ ফোল্ডারের ভেতরেই, UI থেকে এডিটযোগ্য
3. **First-run permission flow + Permission Health Check**
4. **নতুন ফিচারগুলো** ও প্রতিটির কাজের পদ্ধতি
5. **হালনাগাদ সম্পূর্ণ workflow** — প্রথম চালু থেকে undo পর্যন্ত
6. পরবর্তী উন্নতির পথ ও ঝুঁকি

### চূড়ান্ত সিদ্ধান্ত (v2.2)

| বিষয় | সিদ্ধান্ত |
| --- | --- |
| অ্যাপের নাম | **DoDroide** — storage মূল ফোল্ডারও `/storage/emulated/0/DoDroide/` |
| Engine | **অ্যাপের ভেতরেই** (embedded — foreground service-এ `127.0.0.1` সার্ভার), আলাদা Termux লাগবে না |
| বিতরণ | **Google Play Store** — তাই storage প্রধান পথ SAF (১.৩), All files access শুধু sideload বিল্ডে |
| Config format | **JSON** |
| প্রজেক্ট ফোল্ডার | মূলত `DoDroide/projects/`-এর ভেতরে; **চাইলে ফোনের যেকোনো ফোল্ডারও** external প্রজেক্ট হিসেবে খোলা যাবে (১.৬) |
| টার্মিনাল টুলস | **পূর্ণাঙ্গ** — bash, git, টুলচেইন প্রথম ভার্সন থেকেই (৪.১) |
| Browser agent | **প্রধান প্রায়োরিটি** — agent সরাসরি ব্রাউজ করবে: সাইটে গিয়ে অ্যাকাউন্ট খোলা, ফর্ম পূরণ, "এই সাইট কোন কোন API ব্যবহার করছে" ধরা (৪.১) |

---

## ১. Storage কাঠামো: অ্যাপের নিজের ফোল্ডার

### ১.১ মূল নিয়ম

- অ্যাপের নাম অনুযায়ী (`DoDroide`) shared storage-এ **একটাই মূল ফোল্ডার** থাকবে: `/storage/emulated/0/DoDroide/`
- তার ভেতরে দুটি বড় অংশ: `app/` (অ্যাপের নিজের সব কিছু) ও `projects/` (ব্যবহারকারীর প্রজেক্ট)
- একটি প্রজেক্ট = `projects/`-এর ভেতরে **একটি ফোল্ডার**, প্রজেক্টের সব ফাইল ও তার agent-ফাইল (session, snapshot, artifact, project config) সেই ফোল্ডারেই থাকবে
- অ্যাপ আনইনস্টল করলেও এই ফোল্ডার মুছবে না — কাজ হারাবে না

### ১.২ পুরো ফোল্ডার-ট্রি

```
/storage/emulated/0/DoDroide/          ← অ্যাপের মূল ফোল্ডার
│
├── app/                                  ← অ্যাপের নিজের অংশ
│   ├── config.json                       ← মূল কনফিগ (UI থেকে এডিটযোগ্য)
│   ├── router.json                       ← মডেল রাউটার/Fallback কনফিগ (UI থেকে এডিটযোগ্য)
│   ├── permissions.json                  ← টুলভিত্তিক allow / ask / deny নিয়ম
│   ├── mcp.json                          ← MCP সার্ভার তালিকা
│   ├── agents/                           ← নিজের agent ডেফিনেশন
│   ├── skills/                           ← গ্লোবাল skills (SKILL.md)
│   ├── commands/                         ← নিজের slash command (নাম.md)
│   ├── rules/                            ← গ্লোবাল AGENTS.md
│   ├── themes/                           ← DESIGN.md ও থিম ফাইল
│   ├── i18n/                             ← bn.json, en.json
│   ├── logs/                             ← engine, router, crash লগ (রোটেট হবে)
│   ├── cache/                            ← অস্থায়ী ফাইল, Settings থেকে পরিষ্কারযোগ্য
│   └── backup/                           ← settings backup ZIP
│
├── projects/                             ← সব প্রজেক্ট এখানে
│   └── <project-name>/                   ← প্রতি প্রজেক্ট একটি ফোল্ডার
│       ├── (সোর্স কোড, যেভাবে সে চায়)
│       ├── AGENTS.md                     ← প্রজেক্টের agent rules
│       ├── skills/                       ← প্রজেক্টের skills
│       └── .codingagent/                 ← প্রজেক্টের agent-ফাইল (git-এ গেলে .gitignore)
│           ├── project.json              ← প্রজেক্ট-ভিত্তিক config override
│           ├── permissions.json          ← এই প্রজেক্টের allow/ask/deny override
│           ├── sessions/                 ← chat/IDE session (JSON, resume করা যাবে)
│           ├── snapshots/                ← পরিবর্তনের snapshot (undo-র ভিত্তি)
│           ├── artifacts/                ← plan, task list, walkthrough, screenshot
│           └── context/                  ← প্রজেক্ট সারসংক্ষেপ, /init-এ তৈরি
│
└── shared/                               ← সব প্রজেক্টে কাজে লাগে
    ├── templates/                        ← নতুন প্রজেক্টের টেমপ্লেট
    ├── snippets/                         ← কোড snippet লাইব্রেরি
    └── prompts/                          ← prompt/prompt-chain লাইব্রেরি
```

### ১.৩ Android-এর বাস্তবতা — Play Store হওয়ায় পথ বাছাই

Android 11+ সরাসরি shared storage লেখায় বাধা দেয়। DoDroide **Play Store**-এ যাবে, তাই পথের ক্রম এখন এমন:

| পথ | কীভাবে | কখন ব্যবহার |
| --- | --- | --- |
| **B. SAF (folder pick) — প্রধান পথ** | `ACTION_OPEN_DOCUMENT_TREE` দিয়ে ব্যবহারকারী একবার `DoDroide` ফোল্ডার বাছে; অনুমতি স্থায়ী থাকে | Play Store বিল্ডে এটাই মূল পথ |
| C. App-private ফোল্ডার — fast mode | `/sdcard/Android/data/com.dodroide.app/files/DoDroide/` | বড় প্রজেক্টে গতি বাড়াতে; অনুমতি লাগে না, কিন্তু আনইনস্টলে মুছে যায় — চালু করার আগে সতর্ক বার্তা |
| A. All files access — শুধু sideload বিল্ডে | `MANAGE_EXTERNAL_STORAGE` | Play-র নীতিতে এটা সাধারণত মেলে না; চাইলে আলাদা sideload APK-তে রাখা যাবে |

- Play Store নীতি: `MANAGE_EXTERNAL_STORAGE` শুধু নির্দিষ্ট ধরনের অ্যাপে (ফাইল ম্যানেজার ইত্যাদি) অনুমোদিত — coding agent অ্যাপ হিসেবে এই অনুমতি চাইলে রিজেকশনের ঝুঁকি
- SAF ধীর হওয়ার সমাধান — **fast mode**: অ্যাপ নিজের private ফোল্ডারে (পথ C) কাজ করবে আর দরকারমতো ব্যাচ করে SAF ফোল্ডারে sync করবে; সেটিং থেকে চালু/বন্ধ
- কোন পথ চলছে তা Settings → General → Storage-তে দেখাবে; পথ বদলালে পুরনো ফোল্ডার থেকে migration একবারে চলবে (প্রগ্রেস দেখিয়ে)

### ১.৪ Engine অ্যাপের ভেতরে (embedded) — কীভাবে কাজ করবে

- ইঞ্জিন (agent loop + টুল এক্সিকিউশন) অ্যাপের ভেতরেই থাকবে; অ্যাপ চালু হলে foreground service একটি স্থানীয় সার্ভার শুরু করবে: `127.0.0.1:4096` — UI ও ইঞ্জিন ফোনেই কথা বলবে, আলাদা কিছু ইনস্টল করতে হবে না
- **Play Store নীতি মাথায় রেখে**: ইঞ্জিনের কোড APK-র ভেতরেই বান্ডিল থাকবে — runtime-এ ইন্টারনেট থেকে executable কোড নামানো Play-তে নিষিদ্ধ; মডেলের কাজ হবে শুধু রাউটারের মাধ্যমে
- ফাইল অপারেশন চলবে SAF/fast mode পথে; কমান্ড চলবে অ্যাপে বান্ডিল **পূর্ণাঙ্গ টার্মিনাল টুলচেইনে** (bash, git, coreutils; python/node ইত্যাদি মডিউলে) — সব কমান্ড `permissions.json`-এর allow/blocked নিয়মের অধীনে (৪.১)
- Termux এখন আর দরকার নেই, তবু চাইলে ব্যবহার করা যাবে: প্রজেক্ট `/sdcard/DoDroide/projects/`-এ থাকায় Termux-এ `~/storage/shared/DoDroide/projects/<project>` সিমলিংকে একই ফাইল পাওয়া যাবে (একবার `termux-setup-storage`)
- ভবিষ্যতে remote engine (SSH, ৪.৩-১৪) একই `server.host` ফিল্ড বদলে যুক্ত হবে — embedded ডিফল্ট, রিমোট ঐচ্ছিক

### ১.৫ নিয়মকানুন

- প্রজেক্টের নাম ফোল্ডারের নাম; অবৈধ অক্ষর হলে অ্যাপ নিজে থেকে পরিষ্কার নাম দেবে
- প্রজেক্ট মোছার আগে দুইবার জিজ্ঞেস; `Delete project + files` ও `Remove from list only` আলাদা অপশন
- `cache/` ও `logs/`-এর সীমা আছে (যেমন 500 MB); সীমা ছাড়লে পুরনোটা মুছবে
- Backup হবে `app/backup/`-এ: config, rules, skills, sessions (চাইলে); **API key ও token কখনো backup-এ যাবে না** যদি না ব্যবহারকারী নিজে টিক দেয়

### ১.৬ যেকোনো ফোল্ডার খোলা (external project)

- চাইলে `DoDroide/projects/`-এর বাইরের যেকোনো ফোল্ডার (যেমন Download-এর একটি ফোল্ডার) প্রজেক্ট হিসেবে খোলা যাবে: SAF-এ সেই ফোল্ডারের অনুমতি নিয়ে (প্রতি ফোল্ডারে একবার) Projects তালিকায় "external" ব্যাজসহ যুক্ত হবে
- External প্রজেক্টেও সব ফিচার চলবে, তবে SAF-এর কারণে গতি কিছুটা কম হতে পারে; `.codingagent/` ফোল্ডার সেই প্রজেক্টের ভেতরেই তৈরি হবে
- বাইরের ফোল্ডারে লেখার আগে স্পষ্ট অনুমতি চাওয়া হবে; root-level (যেমন `/sdcard` পুরোটা) বাছার সুযোগ থাকবে না — নির্দিষ্ট প্রজেক্ট ফোল্ডারই বাছতে হবে

---

## ২. Config ব্যবস্থা: অ্যাপ ফোল্ডারের ভেতরেই

### ২.১ কোথায় কী থাকবে

| ফাইল | কী ধরে | UI-তে কোথা থেকে এডিট হয় |
| --- | --- | --- |
| `app/config.json` | থিম, ভাষা, এডিটর, সার্ভার URL, storage পথ, background, guard, sync | Settings → General/Advanced |
| `app/router.json` | প্রোভাইডার key, fallback chain-এর ক্রম, default model, planning model | Settings → Models & keys |
| `app/permissions.json` | টুলভিত্তিক allow/ask/deny, allowed/blocked command তালিকা | Settings → Permissions |
| `app/mcp.json` | MCP সার্ভার | Settings → Rules/Skills/MCP |
| `<project>/.codingagent/project.json` | সেই প্রজেক্টের override | Project settings |

### ২.২ প্রধান বৈশিষ্ট্য — opencode-এর মতো

- **সব config সাধারণ টেক্সট ফাইল**: ব্যবহারকারী চাইলে ফাইল ম্যানেজার বা অ্যাপের এডিটর দিয়ে সরাসরি এডিট করবে; UI আর ফাইল দুই পথেই একই ফাইল বদলায়
- **Config Editor স্ক্রিন** (নতুন, Settings-এর ভেতরে): বাঁয়ে ফাইল তালিকা, ডানে JSON এডিটর — syntax highlighting, schema hint (প্রতিটি ফিল্ডের অর্থ ভাসমান টুলটিপ), ভুল থাকলে লাইন ধরে দেখানো, `Validate`, `Save & Reload`, `Reset to default`, `Open raw file` বাটন
- **Hot reload**: config ফাইলে বাইরে থেকে (ফাইল ম্যানেজার/Termux) পরিবর্তন হলে ফাইল ওয়াচার ধরে নেবে, চালু session-এ সাথে সাথে প্রযোজ্য হবে — অ্যাপ বন্ধ করতে হবে না
- **ভুল থাকলে নিরাপদ**: JSON ভাঙা থাকলে অ্যাপ তা অগ্রাহ্য করে শেষ ভালো মান রাখবে, লগে কোন লাইনে ভুল তা লিখবে, আর UI-তে "config ভুল আছে" চিপ দেখাবে
- **Schema সংস্করণ**: `configVersion` ফিল্ড থাকবে; অ্যাপ আপডেটে নতুন ফিল্ড এসে পুরনো মান বদলাবে না

### ২.৩ Config-এর ক্রম (কোনটা কার উপরে)

```
সিস্টেম default  →  app/config.json  →  <project>/.codingagent/project.json  →  session-এর অস্থায়ী বদল
```

- ভেতরের স্তর বাইরের স্তরকে ঢেকে দেয় (override)
- প্রতিটি Settings পাতায় দেখাবে: মানটা কোন স্তর থেকে এসেছে (App / Project / Default) — প্রজেক্টে গিয়ে override করা যায় বোঝার জন্য

### ২.৪ `config.json`-এর নমুনা (শুরুর মান)

```json
{
  "configVersion": 1,
  "app": { "theme": "dark", "language": "bn", "fontScale": 1.0 },
  "server": { "engine": "embedded", "host": "127.0.0.1", "port": 4096, "autoStart": true, "healthIntervalSec": 30 },
  "storage": { "mode": "saf", "root": "/storage/emulated/0/DoDroide", "fastMode": false },
  "editor": { "fontSize": 14, "tabSize": 2, "wordWrap": true, "autoSave": true },
  "router": { "configFile": "router.json", "defaultModel": "auto", "retryBackoffSec": [2, 5, 15] },
  "permissions": { "configFile": "permissions.json", "preset": "askRisky" },
  "background": { "keepAlive": true, "foregroundService": true, "notifyOnDone": true, "notifyOnApproval": true },
  "guard": { "secretScan": true, "blockedPaths": [".env", "**/secrets/**", "**/*.pem"], "redactSecretsInChat": true },
  "sync": { "autoPullOnOpen": true, "autoPushOnFinish": false, "deviceName": "tab" },
  "privacy": { "sendTelemetry": false }
}
```

`router.json`-এর নমুনা:

```json
{
  "configVersion": 1,
  "baseUrl": "http://localhost:3001/v1",
  "unifiedKeyRef": "app-secure-store:unified",
  "providers": [
    { "name": "provider-a", "model": "model-a", "status": "active" },
    { "name": "provider-b", "model": "model-b", "status": "backup" }
  ],
  "fallbackOrder": ["provider-a", "provider-b"],
  "planningModel": "model-b",
  "limits": { "maxRetries": 3, "cooldownOnRateLimitSec": 60 }
}
```

- Key সরাসরি JSON-এ লেখা যাবে না: অ্যাপ key-কে Android Keystore-এ রাখবে, JSON-এ শুধু রেফারেন্স (`app-secure-store:...`)। যিনি ফাইল এডিট করবেন তিনি চাইলে খালি রেফারেন্সের জায়গায় কী বসাতে পারবেন — সে ক্ষেত্রে অ্যাপ সতর্ক করবে
- **প্রজেক্ট সুইচ করলে config বদলায়, ফোল্ডার না** — সব প্রজেক্ট একই মূল ফোল্ডারের ভেতরে থাকে, শুধু active project pointer বদলায়

---

## ৩. First-run Permission Flow

### ৩.১ কী কী অনুমতি লাগবে

| অনুমতি | কেন লাগে | কখন চাওয়া হবে | বাধ্যতামূলক? |
| --- | --- | --- | --- |
| SAF ফোল্ডার অনুমতি | `DoDroide` মূল ফোল্ডারে ও external প্রজেক্ট ফোল্ডারে পড়া-লেখা | Setup ধাপ ১ | হ্যাঁ |
| Notification (A13+) | কাজ শেষ / অনুমোদনের খবর | Setup ধাপ ৪ | হ্যাঁ |
| Foreground service (dataSync) | অ্যাপ মিনিমাইজ করলেও embedded engine চলা | অনুমতির দরকার নেই, শুধু ঘোষণা | — |
| Battery optimization থেকে বাদ | Xiaomi/Samsung ব্যাকগ্রাউন্ড মারার থেকে বাঁচা | Setup ধাপ ৪ | জোরালো সুপারিশ |
| Wake lock | লম্বা কাজে ফোন ঘুমালেও agent চলা | নিজে থেকে চালু | — |
| In-app WebView (browser) | agent সরাসরি ব্রাউজ: পেজ, ফর্ম, login, API capture | Android অনুমতি লাগে না; প্রতিটি browser action `permissions.json` নিয়মে | — |
| Microphone | voice input | পরে, প্রথম ব্যবহারে | না |
| Biometric | app lock | পরে, App lock চালু করলে | না |
| Network state | সার্ভার/ইন্টারনেট অবস্থা | নিজে থেকে (runtime অনুমতি লাগে না) | — |

### ৩.২ Setup উইজার্ড (স্ক্রিন ১-এর হালনাগাদ সংস্করণ, ৫ ধাপ)

```
ধাপ ১: Storage        → DoDroide ফোল্ডার বানানো/বাছা (SAF অনুমতি)
ধাপ ২: ইঞ্জিন         → embedded ইঞ্জিন চালু হবে; Test connection দিয়ে যাচাই, সফল/ব্যর্থ বার্তা
ধাপ ৩: মডেল রাউটার    → base URL, unified key (show/hide), Test key, model=auto
ধাপ ৪: অনুমতি         → এক পাতায় সব অনুমতির তালিকা + প্রতিটির জন্য Enable বাটন
ধাপ ৫: শেষ            → Health check চালু → সব সবুজ হলে Projects-এ নিয়ে যাওয়া
```

- প্রতিটি ধাপে **Skip করা যাবে না** যেটা বাধ্যতামূলক; যেটা না, সেটায় "পরে" অপশন থাকবে এবং Health Check-এ হলুদ চিপ থাকবে
- মাঝপথে অ্যাপ বন্ধ হলে আবার খুললে যেই ধাপে ছিল সেখান থেকে শুরু
- সব ধাপ শেষে `app/config.json` ও `permissions.json` লেখা হয় — মানে setup নিজেই প্রথম config ফাইল বানায়

### ৩.৩ Permission Health Check স্ক্রিন (নতুন)

- স্থান: Settings → Permissions → "Health check" ট্যাব, এবং টপবারের সার্ভার চিপে লম্বা চাপ দিলেও খোলে
- এক পাতায় তালিকা: প্রতিটি অনুমতির সামনে চিপ — **সবুজ (ঠিক) / হলুদ (পরে দেওয়া যাবে) / লাল (নেই, কাজ আটকাবে)**
- উপরে বড় স্ট্যাটাস: "সব ঠিক আছে" / "৩টি সমস্যা"
- প্রতিটি লাল আইটেমের সাথে দুটি বাটন: **Enable** (সরাসরি system settings-এর সংশ্লিষ্ট পাতায় নিয়ে যাবে) ও **আবার চেক**
- শুধু অনুমতি নয়, সাথে চেক হবে: embedded সার্ভার চলছে কি না, রাউটার key বৈধ কি না, storage ফোল্ডারে লেখা যায় কি না (টেস্ট ফাইল লিখে-মুছে), বান্ডিল git চলছে কি না, খালি জায়গা কত
- প্রথম পাতায় **"Check now" বাটন** ও স্বয়ংক্রিয় পরীক্ষা: অ্যাপ খোলার সময় নীরবে চেক হয়, সমস্যা থাকলে টপবারে লাল ডট
- কাজ চলার মাঝে অনুমতি হারালে (ব্যবহারকারী settings থেকে খুলে দিলে) agent থেমে "Health check দেখুন" বার্তা দেবে

---

## ৪. নতুন ফিচার (আগের প্ল্যানে যোগ হচ্ছে)

প্রতিটির সাথে কীভাবে কাজ করবে তা লেখা আছে। তিন স্তরে ভাগ করা।

### ৪.১ প্রধান প্রায়োরিটি — ব্রাউজ করা agent ও পূর্ণাঙ্গ টার্মিনাল (প্রথম ভার্সনেই)

#### ক. Browser subagent — agent সরাসরি ব্রাউজ করবে

**কী করতে পারবে (আপনার উদাহরণ ধরে):**

- **"এই সাইটে গিয়ে অ্যাকাউন্ট খুলো"** — agent নিজে পেজ খুলবে, ফর্মের ফিল্ড চিনবে, নাম-ইমেইল-পাসওয়ার্ড ভরবে; **submit/login-এর আগে অনুমোদন চাইবে** (amber কার্ড); OTP/ইমেইল ভেরিফিকেশন লাগলে আপনাকে জিজ্ঞেস করবে, আপনি দিলে সেখান থেকে চালিয়ে যাবে
- **"এই ব্রাউজার থেকে বলো কী কী API চলছে"** — সাইট চলার সময় সব network রিকোয়েস্ট ধরে রাখবে (URL, method, status, request/response সারসংক্ষেপ); একটি **Captured APIs প্যানেল**-এ তালিকা দেখাবে — সেখান থেকে ফাইল হিসেবে সেভ (`api-doc.json`) বা প্রজেক্টে ইমপোর্ট করা যাবে
- বাকি কাজ: পেজ খোলা, ক্লিক, টাইপ, ফর্ম পূরণ, ডেটা extract (টেবিল→CSV), UI টেস্ট, স্ক্রিনশট, পুরো ব্রাউজিং রেকর্ডিং

**কীভাবে কাজ করবে (প্রযুক্তি পথ):**

- অ্যাপের ভেতরে embedded **WebView** (Chromium) — Android WebView-এর বিল্ট-ইন remote debugging (Chrome DevTools Protocol) দিয়ে agent DOM পড়বে, ক্লিক/টাইপ করবে, JavaScript চালাবে, স্ক্রিনশট নেবে, network রিকোয়েস্ট ধরবে
- Play Store-নিরাপদ: বাইরে থেকে কিছু নামানো হয় না, WebView Android-এর নিজের অংশ
- Cookies/login **প্রজেক্ট বা browser profile অনুযায়ী আলাদা** রাখা যাবে; প্রতিটি ব্রাউজ-কাজ session-এ "browser session" artifact হয়ে জমবে
- **Take over** বাটন সবসময় খোলা — মাঝপথে আপনি নিজে চালাতে পারবেন, শেষে agent ফেরত নিয়ন্ত্রণ
- প্রতিটি action (open, click, type, extract) লগ হবে — পরে একই ধাপ **পুনরাবৃত্তি/প্লেব্যাক** করা যাবে (মানে একই কাজ দ্বিতীয়বার এক কমান্ডে)

**নিয়ম ও সীমা:**

- `permissions.json`-এ browser টুলের আলাদা নিয়ম: `open page` সাধারণত allow, `type text` ask-নীতিমাফিক, **`submit form` / `login` ask**, `payment` / `delete account` ডিফল্ট deny
- পাসওয়ার্ড টাইপ করা হলে UI ও লগে masked থাকবে; সাইটের শর্ত ও আইন মানা ব্যবহারকারীর দায়িত্ব
- ভারী পেজে ফোনের RAM সীমা — প্রয়োজনে image-off/light মোড

#### খ. পূর্ণাঙ্গ টার্মিনাল — সব কমান্ড চলবে

- প্রথম ভার্সন থেকেই বান্ডিল: **bash, git, coreutils** এবং টুলচেইন মডিউল (python, node, কম্পাইলার) — agent ও আপনি দুজনেই যেকোনো কমান্ড চালাতে পারবেন, স্ক্রিন ৯-এর পূর্ণাঙ্গ টার্মিনালও v1-এই থাকবে
- APK সাইজ সমস্যা এড়াতে টুলচেইন **Play Feature Delivery**-তে (install-time বা on-demand APK মডিউল) থাকবে — Play-র নিজের চ্যানেল, নীতি ভাঙে না
- সব কমান্ড `permissions.json`-এর allowed/blocked তালিকার অধীনে; টার্মিনাল session প্রজেক্টের `.codingagent/`-এ জমা হবে

### ৪.২ স্তর ১ — প্রথম ভার্সনেই থাকা উচিত

**১. App lock (PIN/বায়োমেট্রিক)**
কীভাবে: চালু করলে অ্যাপ খুলতেই ফিঙ্গারপ্রিন্ট/PIN চাইবে; `app/config.json`-এ `appLock: {enabled, method}`। কারণ অ্যাপে API key, git token ও গোপন কোড থাকে — ফোন অন্য হাতে গেলে সুরক্ষা।

**২. Secret guard (গোপন তথ্য রক্ষক)**
কীভাবে: agent যা কিছু মডেলে পাঠাবে ও push করার আগে স্ক্যানার চলবে — `.env`, `*.pem`, password/token-এর প্যাটার্ন। পাওয়া গেলে তিন অপশন দেখাবে: লাল ব্লক (পাঠানো হবে না), লুকিয়ে পাঠানো (সেই ফাইল প্রসঙ্গ থেকে বাদ), তবু পাঠানো (সতর্কতার পর)। নিয়ম `permissions.json`-এর `guard` অংশে এডিটযোগ্য।

**৩. Background keep-alive + নোটিফিকেশন কন্ট্রোল**
কীভাবে: foreground service চালু হলে স্থায়ী নোটিফিকেশন থাকবে — "Agent চলছে · ২টি কাজ" — নোটিফিকেশন থেকেই **Stop**, **Approve**, **Open**। এতে অ্যাপ ছাড়া অনুমোদন দেওয়া যাবে আর Android প্রসেসও মারবে না।

**৪. Share-to-agent**
কীভাবে: Android share sheet-এ অ্যাপটি টার্গেট হবে। যেকোনো অ্যাপ থেকে টেক্সট/লিংক/ফাইল share করলে "কোন প্রজেক্টে পাঠাবেন?" জিজ্ঞেস করে চালু session-এ বসিয়ে দেবে। ব্রাউজারে পাওয়া error সরাসরি agent-কে দেখানোর সবচেয়ে সহজ পথ।

**৫. Open-with ফাইল সংযোগ**
কীভাবে: ফাইল ম্যানেজারে যেকোনো কোড ফাইলে "Open with → DoDroide" দিলে অ্যাপ খুলে ফাইলটি এডিটরে দেখাবে (ফাইলটি যদি DoDroide-এর ভেতরে না হয়, পড়া-শুধু মোডে খুলবে ও "প্রজেক্টে কপি করে খুলুন" অপশন দেবে)।

**৬. Health check + Doctor** — ৩.৩-এ বর্ণিত।

**৭. Rate-limit স্মার্ট অপেক্ষা**
কীভাবে: রাউটার "৪২৯ rate limited" পেলে শুধু পরের প্রোভাইডারে না গিয়ে, config-এর `cooldownOnRateLimitSec` অনুযায়ী অপেক্ষা করে একই প্রোভাইডারে আবার চেষ্টা করতে পারবে; UI-তে "সব key limit-এ · ৪৫ সেকেন্ড পরে আবার" কাউন্টডাউন।

### ৪.৩ স্তর ২ — দ্বিতীয় ধাপে

**৮. Usage & quota tracker**: প্রতি প্রোভাইডার/মডেল অনুযায়ী request, token, আনুমানিক খরচ, দিন-ভিত্তিক গ্রাফ; limit-এর কাছাকাছি হলে হলুদ চিপ। ডেটা `app/logs/usage.jsonl`-এ জমবে, Settings → Usage-তে দেখা যাবে।

**৯. Prompt/snippet/prompt-chain লাইব্রেরি**: `shared/prompts/` ও `shared/snippets/`-এ ফাইল; চ্যাট ইনপুটে `#` দিয়ে ডাকা যাবে (`#bugfix`, `#refactor`)। লম্বা বারবার লেখা বাঁচবে।

**১০. Voice input**: মাইক্রোফোন বাটন → Android speech-to-text → ইনপুট বক্সে টেক্সট; পাঠানোর আগে এডিট করা যাবে। অনুমতি প্রথম ব্যবহারে।

**১১. ছবি/স্ক্রিনশট attach**: চ্যাটে ছবি পাঠানো যাবে (vision-capable মডেলে); "এই UI ভাঙা কেন?" — স্ক্রিনশট দিয়ে জিজ্ঞেস করার জন্য। ছবি session ফোল্ডারে সংরক্ষিত হবে।

**১২. Cross-session search**: History-তে শুধু তালিকা নয় — সব পুরনো চ্যাটের ভেতরে টেক্সট খোঁজা; ফল ক্লিক করলে সেই session-এর ওই বার্তায় জাম্প।

**১৩. Session branch/fork**: কোনো বার্তা থেকে "fork" করলে সেখান থেকে নতুন শাখা session — একই সমস্যার দুটি সমাধান আলাদা করে চালানোর জন্য। snapshot ব্যবস্থাই এর ভিত্তি।

**১৪. Remote engine (SSH)**: embedded ইঞ্জিন ফোনে ভারী মনে হলে বা বড় প্রজেক্টে PC/VPS-এ চালিয়ে অ্যাপ SSH tunnel দিয়ে সেই সার্ভারে যুক্ত হবে। Setup-এ engine বাছাই: **embedded (ডিফল্ট) / রিমোট**; রিমোট হলে `server.host` রিমোট ঠিকানা হবে।

**১৫. Crash report + safe mode**: অ্যাপ ক্র্যাশ করলে পরের চালুতে "গতবার বন্ধ হয়েছিল; safe mode (এডিটর বন্ধ, শুধু রিকভারি) খুলব?" জিজ্ঞেস করবে; unsaved এডিটর ফাইল `cache/`-এ থেকে যায়, ফেরত দেওয়া যাবে।

### ৪.৪ স্তর ৩ — পরে, কাজ পাকা হলে

**১৬. Task/TODO board**: plan artifact-এর task list UI-তে টানবোর্ড হবে (Todo/Doing/Done), agent নিজে টিক দেবে।

**১৭. Model playground**: একই prompt দুটি মডেলে পাশাপাশি চালিয়ে ফল মেলানো — কোন মডেল কাজে ভালো তা যাচাইয়ের জন্য।

**১৮. Workspace profile**: "office" ও "personal" প্রোফাইল — আলাদা key সেট, আলাদা git user, আলাদা rules; সুইচ করলে সব একসাথে বদলাবে।

**১৯. Quick widget**: হোম স্ক্রিনে ছোট widget — চালু agent-এর অবস্থা + শেষ বার্তা + Approve/Stop।

**২০. Accessibility পাস**: ফন্ট স্কেল, হাই কনট্রাস্ট, screen reader লেবেল, keyboard-only navigation — পুরো অ্যাপে এক পাস।

---

## ৫. হালনাগাদ সম্পূর্ণ Workflow

### ৫.১ প্রথমবার অ্যাপ খোলা

1. অ্যাপ চেক করবে `app/config.json` আছে কি না → না থাকলে Setup উইজার্ড
2. উইজার্ড ৫ ধাপ (৩.২) → শেষে Health check সবুজ → Projects
3. প্রথম প্রজেক্ট বানান: নাম দিন (টেমপ্লেট বা খালি বা git clone) → `projects/<name>/` তৈরি → `AGENTS.md` ও `.codingagent/` স্বয়ংক্রিয়ভাবে বসবে → `/init` চালিয়ে project context তৈরি

### ৫.২ একটি কাজ চলার পুরো পথ (আগের workflow-এর হালনাগাদ)

1. প্রজেক্ট বাছুন → মোড (IDE/Chat) → কাজ লিখুন
2. Guard প্রথম স্ক্যান: prompt ও সংযুক্ত ফাইলে গোপন তথ্য আছে কি না
3. Agent rules (AGENTS.md), skills, project context পড়বে
4. Planning মোডে plan artifact → মন্তব্য/অনুমোদন; Fast মোডে সরাসরি
5. অনুরোধ FreeLLMAPI হয়ে মডেলে যাবে; ৪২৯/error হলে fallback বা cooldown (৪.২-৭)
6. মডেল টুল চাইলে `permissions.json` অনুযায়ী চলবে বা Allow/Deny কার্ড (নোটিফিকেশন থেকেও)
7. ফল ফেরত → কাজ শেষ না হওয়া পর্যন্ত ৫–৬ ঘুরবে
8. টেস্ট + ব্রাউজার subagent যাচাই
9. Diff review → Accept বা Undo; push-এর আগে আবার secret guard
10. শেষে pull/push (GitHub sync) ও walkthrough artifact জমা

### ৫.৩ Background-এ কাজ চলা

1. অ্যাপ মিনিমাইজ → foreground service চালু, স্থায়ী নোটিফিকেশন
2. অনুমোদন লাগলে নোটিফিকেশন + (চালু থাকলে) শব্দ; নোটিফিকেশন থেকে Approve/Deny
3. Android প্রসেস তবু মারলে: পরের চালুতে "গত কাজ অসম্পূর্ণ — Resume?" বার্তা; session ও snapshot থেকে সেখান থেকেই আবার
4. ব্যাটারি খুব কমলে (১৫%-এর নিচে) agent নিজে থেমে জিজ্ঞেস করবে

### ৫.৪ Config এডিটের workflow

1. Settings → Config editor → ফাইল বাছুন (যেমন `permissions.json`)
2. সরাসরি এডিট / UI-ফর্ম দিয়ে এডিট — দুটোই একই ফাইলে লেখে
3. Validate → ভুল থাকলে লাইন দেখাবে; ঠিক হলে Save & Reload → চালু session-এ সাথে সাথে প্রযোজ্য
4. বাইরে (Termux/ফাইল ম্যানেজার) এডিট করলেও hot reload ধরবে; ভাঙা JSON হলে আগের ভালো মান চলবে ও চিপ দেখাবে

### ৫.৫ প্রজেক্ট মোভ/ব্যাকআপ workflow

1. Settings → Backup → কী কী নেবেন টিক (config, rules, skills, sessions, প্রজেক্ট) → `app/backup/backup-YYYYMMDD.zip`
2. Restore: ZIP বাছুন → কোন অংশ ফেরত হবে → key না থাকলে বলবে "key আলাদা দিন"
3. নতুন ফোনে: অ্যাপ ইনস্টল → Setup-এ "Restore backup" অপশন → storage পথ এক হলে প্রজেক্ট সরাসরি ফেরে

---

## ৬. UI প্ল্যানে যোগ/বদল

| স্ক্রিন | বদল |
| --- | --- |
| স্ক্রিন ১ (Setup) | ৩ ধাপ → **৫ ধাপ** (storage ও permissions যোগ) |
| স্ক্রিন ১৩ (Permissions) | নতুন ট্যাব: **Health check** (৩.৩) |
| Settings | নতুন সেকশন: **Config editor** (২.২) ও **Usage** |
| স্ক্রিন ৮ (Browser agent) | **প্রধান প্রায়োরিটি — প্রথম ভার্সনেই**; নতুন: Captured APIs প্যানেল, Take over, ফর্ম/login অনুমোদন কার্ড, action প্লেব্যাক (৪.১ক) |
| স্ক্রিন ৯ (Terminal) | **প্রথম ভার্সনেই** — পূর্ণাঙ্গ টুলচেইন বান্ডিল (৪.১খ) |
| স্ক্রিন ১৬ (খালি অবস্থা) | নতুন কার্ড: "permissions নেই", "storage লেখা যাচ্ছে না", "safe mode" |
| স্ক্রিন ১৭ (GitHub sync) | push-এর আগে secret guard-এর ফলাফল দেখাবে |
| টপবার | সার্ভার চিপে লাল ডট = health সমস্যা; লম্বা চাপ = Health check খুলবে |
| চ্যাট ইনপুট | নতুন বাটন: মাইক (voice), ছবি attach, `#` prompt লাইব্রেরি |

Stitch-এর জন্য নতুন prompt (স্ক্রিন ১-এর হালনাগাদ ও Health check):

```
Follow the project DESIGN.md. First-run setup, 5 steps with a progress indicator:
Step 1 storage folder (create/select DoDroide folder, grant SAF access), Step 2 engine
check (embedded engine auto-starts, Test connection button), Step 3 model router (base
URL, key, Test key), Step 4
permissions checklist with Enable buttons and status chips, Step 5 health check
summary (all green / problems list) with Finish button. Back and Continue buttons.
```

```
Follow the project DESIGN.md. Permission health check screen: large status banner
("All good" or "3 issues"), list of permissions and checks (storage write test,
server reachable, router key valid, git installed, free space) each with a green /
amber / red status chip, per-item Enable (opens system settings) and Re-check
buttons, and a "Check now" action at the top.
```

```
Follow the project DESIGN.md. Browser agent screen: URL bar, embedded page preview
on the left, action log on the right (open, click, type, extract, form), a
"Captured APIs" panel listing detected network requests with method, status and
URL and a Save button, buttons Pause, Take over, Stop, an amber approval card
shown before any form submit or login (with Approve and Deny), and a note that
password fields are masked. Reuse the top bar and navigation rail.
```

---

## ৭. কোড করার ক্রম (হালনাগাদ)

1. **ভিত্তি**: storage ম্যানেজার (SAF প্রধান + fast mode ফলব্যাক), embedded engine service (`127.0.0.1` সার্ভার), **পূর্ণাঙ্গ টার্মিনাল টুলচেইন বান্ডিল** (bash/git মূল APK, python/node মডিউলে), **WebView + CDP browser-control স্তর** (৪.১ক), config লোডার + hot reload, ফোল্ডার তৈরির লজিক
2. **প্রথম ভার্সন**: Setup ৫-ধাপ + health check, Projects, IDE, Chat, Diff, Models & keys, Permissions, **Browser agent (স্ক্রিন ৮)**, **পূর্ণাঙ্গ Terminal (স্ক্রিন ৯)**, খালি অবস্থা — সাথে App lock, keep-alive নোটিফিকেশন, secret guard, share-to-agent
3. **দ্বিতীয়**: Plan/artifacts, Command palette, History, General settings, Config editor, Usage tracker, voice, ছবি attach
4. **তৃতীয়**: Agent Manager, Rules/Skills/MCP পাতা, remote engine (SSH), session fork, playground

কারণ: storage আর config লজিক সব স্ক্রিনের নিচে থাকে — এগুলো প্রথমে ঠিক না থাকলে পরে সবকিছু আবার ছুঁতে হবে।

> **বানানোর ফাইল**: কোড করার ক্রমটি এখন **"DoDroide — Build Roadmap ও Phase Plan (AI agent দিয়ে বানানোর ফাইল)"**-এ phase-ভিত্তিক কাজ তালিকা হয়ে আছে (Phase 0–10), সাথে crash-free ও background চলার লৌহ নিয়ম ও প্রতি phase-এর গ্রহণযোগ্যতা পরীক্ষা। agent দিয়ে বানানোর সময় সেই ফাইলটিই মূল নির্দেশনা — এই অংশটি তার সারসংক্ষেপ।

---

## ৮. ঝুঁকি ও সীমাবদ্ধতা (হালনাগাদ)

- **Play Store নীতি**: `MANAGE_EXTERNAL_STORAGE` চাইলে রিজেকশনের ঝুঁকি, তাই SAF প্রধান; SAF বড় প্রজেক্টে ধীর হলে fast mode (app-private + ব্যাকগ্রাউন্ড sync) ভরসা
- Embedded ইঞ্জিন ফোনের মেমরি ও ব্যাটারি বেশি খাবে — কম RAM-এর ফোনে বড় প্রজেক্ট ভারী হতে পারে; তখন remote engine (৪.৩-১৪) বিকল্প
- পূর্ণাঙ্গ টুলচেইন APK বড় করবে — সমাধান: bash/git মূল APK-তে, python/node/কম্পাইলার **Play Feature Delivery** মডিউলে (দরকারমতো নামবে); sideload বিল্ডে সব একসাথে
- Browser subagent: ভারী ওয়েবসাইটে WebView RAM বেশি খায় এবং সব সাইট WebView-এ একরকম চলে না — তাই light মোড ও Take over বাঁচানো তুলনা রাখুন; সাইটের শর্ত ভেঙে অটোমেশন চালালে অ্যাকাউন্ট ব্লক হতে পারে
- Xiaomi/Samsung-এ ব্যাটারি অপটিমাইজেশন থেকে বাদ না নিলে background কাজ মাঝপথে মারা যেতে পারে; তবুও মারলে Resume ব্যবস্থাই ভরসা
- Config ফাইল বাইরে থেকে ভুল এডিট হলে অ্যাপ বিকল হতে পারে — তাই validate + শেষ ভালো মান fallback বাধ্যতামূলক
- Secret guard শতভাগ নিরাপত্তা নয় — গুরুত্বপূর্ণ key তবুও অ্যাপের রিচের বাইরে রাখা ভালো
- আগের ফাইলের ঝুঁকি (ফ্রি মডেলের মান ও limit, tool calling-এর দুর্বলতা) অবিকৃত থাকছে

---

## ৯. সিদ্ধান্ত ও বাকি প্রশ্ন

**ঠিক হয়ে গেছে:** নাম **DoDroide** · engine **অ্যাপের ভেতরে** (embedded) · বিতরণ **Play Store** · config format **JSON** · **যেকোনো ফোল্ডার খোলা যাবে** (external project, ১.৬) · **পূর্ণাঙ্গ টার্মিনাল টুলস প্রথম ভার্সনেই** (৪.১খ) · **browser subagent প্রধান প্রায়োরিটি** — সরাসরি ব্রাউজ, অ্যাকাউন্ট খোলা, API capture (৪.১ক)।

খুব ছোট ২টি প্রশ্ন রইল — এগুলো প্ল্যানের গড়ন বদলাবে না, শুধু বানান/সেটিং পাকা করবে (ডিফল্ট ধরে নিয়েছি, না বললে এটাই চলবে):

1. Play Store-এর **package id** কী হবে? ডিফল্ট: `com.dodroide.app`
2. UI-এর **ডিফল্ট ভাষা** বাংলা নাকি English? ডিফল্ট: বাংলা

আরেকটি ছোট সিদ্ধান্ত browser-এর জন্য: একই সাইটের **login/cookies কি প্রজেক্ট-ভিত্তিক আলাদা** থাকবে, নাকি অ্যাপে একটাই গ্লোবাল browser profile? ডিফল্ট: **প্রজেক্ট-ভিত্তিক** (নিরাপদ — এক প্রজেক্টের কাজে অন্যটার লগইন প্রভাব ফেলবে না); চাইলে Settings-এ গ্লোবাল profile বানানোর অপশন থাকবে।
