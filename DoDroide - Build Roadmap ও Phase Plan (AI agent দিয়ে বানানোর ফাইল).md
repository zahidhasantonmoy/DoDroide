# DoDroide — Build Roadmap ও Phase Plan (AI agent দিয়ে বানানোর ফাইল)

v1 · ২২ ডিসেম্বর ২০২৬ · সঙ্গী ফাইল: **DoDroide — Master ফিচার, Storage ও Workflow গাইড (v2.2)**

## এই ফাইল কীভাবে ব্যবহার করবেন (AI agent দিয়ে বানানোর নিয়ম)

1. **একবারে একটিই phase** কোনো agent-কে দেবেন। Phase শেষ মানে — তার সব checkbox টিক + গ্রহণযোগ্যতা পরীক্ষা পাস + git commit। তার আগে পরের phase নয়।
2. agent-কে প্রতিবার তিনটি জিনিস দিন: (ক) master ফাইল v2.2, (খ) এই ফাইল, (গ) চলতি phase-এর অংশ + "স্থিরতার লৌহ নিয়ম" ও "ব্যাকগ্রাউন্ড লৌহ নিয়ম" অংশ দুটি।
3. প্রতিটি phase-এর শেষে নিচের কমান্ড-কাজটি করাবেন: phase-টির গ্রহণযোগ্যতা পরীক্ষাগুলো এক এক করে চালিয়ে agent কে ফল দেখান দেওয়া। agent নিজে বলল "সব ঠিক" — এটা যথেষ্ট নয়, পরীক্ষার ফল (log/স্ক্রিনশট) চান।
4. ভুল এলে পুরনো কোড মুছে নয় — agent কে বলবেন সংশ্লিষ্ট ফাইল এডিট করে ঠিক করতে, আবার সেই পরীক্ষা চালাতে।
5. প্রতি phase শেষে git commit, বার্তা হবে phase-এর নাম ও নম্বর দিয়ে (যেমন `phase 3: embedded engine`), যাতে কোন ধাপে কী ভাঙল ধরা যায়।

## প্রযুক্তি স্ট্যাক (ডিফল্ট সিদ্ধান্ত — বদলাতে চাইলে phase 0-এর আগে বলুন)

| অংশ | বাছাই | কারণ |
| --- | --- | --- |
| UI | **Kotlin + Jetpack Compose** | এক কোডবেসে ফোন+ট্যাব, responsive লেআউট master doc-এর মতো |
| Engine | **embedded Node.js runtime** (APK-র asset-এ বান্ডিল, runtime-এ কখনো ডাউনলোড নয়) | agent loop/টুল দ্রুত তৈরি হয়, OpenCode-ধাঁচের ব্যবহার সহজ; foreground service-এ চালু হয়ে `127.0.0.1:4096` সার্ভার হবে |
| Storage | SAF প্রধান + app-private fast mode (master doc ১.৩) | Play Store নীতি |
| Terminal | bundled toolchain binaries, **install-time Play Feature Delivery** মডিউল; pty JNI দিয়ে | পূর্ণাঙ্গ টুলচেইন, APK বড় না হয় |
| Browser | **Android WebView + Chrome DevTools Protocol (CDP)** websocket দিয়ে | বাইরে থেকে কিছু নামানো লাগে না, Play-নিরাপদ |
| Min SDK | 26 (Android 8.0) · Target: সর্বশেষ | পুরনো ফোনও ধরবে |
| নীতি | Offline-first: মডেল কল ছাড়া সব কাজ নেট ছাড়া চলবে | ফোনে নেট ওঠানামা করে |

---

## স্থিরতার লৌহ নিয়ম (crash-free) — প্রতি phase, প্রতি কাজে প্রযোজ্য

agent কে প্রতিবার এই অংশটি দিন; প্রতিটি নিয়ম পরীক্ষাযোগ্য।

1. **Main thread কখনো ব্লক নয়** — সব ফাইল/নেটওয়ার্ক/কমান্ড কাজ coroutine-এ (IO dispatcher); main thread-এ শুধু UI আঁকা। ডিবাগ বিল্ডে StrictMode চালু থাকবে, কোনো ওয়ার্নিং ঠিক করা ছাড়া phase শেষ নয়।
2. **কোনো exception চুপচাপ মরবে না** — প্রতিটি সীমানায় (engine call, ফাইল অপারেশন, মডেল কল, parser) try/catch; তবু এড়িয়ে গেলে global handler ক্র্যাশ লিখবে `app/logs/crash-YYYYMMDD.txt`-এ এবং অ্যাপ চালু অবস্থায় ফিরিয়ে আনার চেষ্টা করবে (UI টুটলে সেশন ডেটা তবু থাকবে)।
3. **ব্যর্থতা দেখানো হবে, চুপ থাকা নিষেধ** — যেকোনো কাজ fail হলে ব্যবহারকারীকে বার্তা + Retry বাটন; "loading" আটকে থাকা UI বোঝায় bug।
4. **মেমরি নিয়ন্ত্রণ** — বড় ফাইল streaming-এ; এডিটরে ১০ MB-র বেশি ফাইল খুলতে সতর্কতা; WebView ভারী পেজে light মোড; টুল আউটপুট চ্যাটে সীমিত অংশ দেখাবে, পুরোটা ফাইলে।
5. **প্রতিটি phase শেষে পরীক্ষা** — ১০ মিনিট monkey test (random touch) + সব নতুন বৈশিষ্ট্য ২০ বার দ্রুত চাপা: **একটি ক্র্যাশ হলে phase শেষ নয়**।
6. **কোনো feature flag ছাড়া অর্ধেক কাজ merge নয়** — agent যা বানাবে তা কাজ করা অবস্থায় বা আড়ালে থাকা অবস্থায় commit হবে, "ভাঙা তবু বিল্ড চলে" নীতিতে।

## ব্যাকগ্রাউন্ড লৌহ নিয়ম (background-এও চলবে) — phase 3 থেকে প্রযোজ্য

1. **Foreground service (dataSync), START_STICKY** — মারা গেলে Android নিজে ফিরিয়ে আনবে; ফিরিয়ে আনতে পারলে WorkManager-এর ১৫ মিনিট পর পর চলা health-check তুলবে।
2. **স্থায়ী নোটিফিকেশন** — "Agent চলছে · n কাজ" + Stop / Approve / Open action বাটন; নোটিফিকেশন ছাড়া service চালু হবে না।
3. **প্রতিটি agent-কাজ journal ফাইলে লেখা হয়** (`<project>/.codingagent/sessions/` + চলতি ধাপ) — প্রসেস যে কোনো সময় মরুক, চালু হলে "গত কাজ অসম্পূর্ণ — Resume?" জিজ্ঞেস করে ওই জায়গা থেকে চলবে।
4. **Battery optimization বাদ নেওয়ার গাইড** প্রথম চালুতেই দেখাবে; বাদ না দিলে সেটিং পাতায় হলুদ চিপ থাকবে।
5. **প্রতি phase-এর পরীক্ষা** — অ্যাপ মিনিমাইজ করে ৩০ মিনিট (কাজ চালু) + একবার ফোন রিবুট + একবার airplane-mode on/off: কাজ থামবে না বা Resume-এ ফিরবে।

---

# Phase তালিকা

## Phase 0 — প্রকল্পের ভিত্তি

**কাজ:**
- [ ] Android Studio প্রজেক্ট: `com.dodroide.app`, Kotlin + Compose, min SDK 26
- [ ] Global crash handler + `app/logs/` লেখা ব্যবস্থা (app-private পথে শুরুতে)
- [ ] মূল নেভিগেশন কাঠামো: টপবার, বাঁ rail (ট্যাব) / নিচের nav (ফোন), ৫টি placeholder পাতা
- [ ] Git repo, `.gitignore`, প্রথম commit
- [ ] Debug বিল্ডে StrictMode চালু

**গ্রহণযোগ্যতা:** অ্যাপ ইনস্টল হয়, খোলে, ট্যাব+ফোন দুই সাইজে নেভিগেশন দেখা যায়; ১০ মিনিট monkey test-এ একটি ক্র্যাশ নেই; ইচ্ছাকৃত exception দিলে log ফাইল লেখা হয় ও অ্যাপ বন্ধ না হয়ে বার্তা দেয়।

## Phase 1 — Storage manager

**কাজ:**
- [ ] SAF ফোল্ডার বাছা + `DoDroide` মূল ফোল্ডার তৈরি (master doc ১.২ ট্রি হুবহু)
- [ ] App-private fast mode (পথ C) + দুই পথের মধ্যে migration
- [ ] ফাইল API স্তর: read / write / list / delete / move — সব কিছু এই স্তর দিয়ে (UI সরাসরি ফাইল ধরবে না)
- [ ] External project যোগ (SAF per-folder অনুমতি, "external" ব্যাজ)
- [ ] Storage পরিস্থিতি পাতা (কোন পথ, খালি জায়গা)

**গ্রহণযোগ্যতা:** Android 8 ও Android 14 এমুলেটর/ডিভাইসে ট্রি তৈরি ও লেখা পরীক্ষা পাস; অনুমতি না দিলে পরিষ্কার বার্তা; ১০,০০০ ফাইলের ফোল্ডার তালিকা ২ সেকেন্ডে (fast mode)।

## Phase 2 — Config ব্যবস্থা

**কাজ:**
- [ ] `config.json`, `router.json`, `permissions.json`, `mcp.json` লোড/সেভ + schema validation
- [ ] Config-এর ক্রম: default → app → project override → session বদল (master doc ২.৩)
- [ ] Hot reload (ফাইল ওয়াচার, ২ সেকেন্ডের মধ্যে প্রযোজ্য)
- [ ] ভাঙা JSON: শেষ ভালো মান চলবে + "config ভুল" চিপ + লগে লাইন নম্বর
- [ ] Config Editor পাতা (ফাইল তালিকা + JSON এডিটর + Validate + Save & Reload)

**গ্রহণযোগ্যতা:** বাইরে থেকে JSON ভাঙা দিলে অ্যাপ বিকল হয় না, শেষ ভালো মান চলে; UI-ফর্ম ও raw ফাইল দুটো একই ফাইল বদলায়; hot reload পরীক্ষা পাস।

## Phase 3 — Embedded engine + background ভিত্তি (সবচেয়ে জরুরি phase)

**কাজ:**
- [ ] Node.js runtime APK asset-এ বান্ডিল, প্রথম চালুতে নিজের পথে খোলা
- [ ] Foreground service: engine চালু `127.0.0.1:4096`, START_STICKY, স্থায়ী নোটিফিকেশন (Stop/Open action)
- [ ] Watchdog: ৩০ সেকেন্ড পর পর engine ping; না সাড়া দিলে restart + বার্তা
- [ ] WorkManager health-check প্রতি ১৫ মিনিট
- [ ] কাজ journal ব্যবস্থা (session ফাইলে প্রতিটি ধাপ) + Resume বার্তা
- [ ] Battery optimization গাইড

**গ্রহণযোগ্যতা:** অ্যাপ মিনিমাইজ করে ৩০ মিনিট engine চলে ও নোটিফিকেশনে অবস্থা দেখায়; প্রসেস force-kill করলে ১৫ মিনিটের মধ্যে নিজে চালু হয়; ফোন রিবুট + airplane toggle পরীক্ষা পাস।

## Phase 4 — Chat মোড (agent loop)

**কাজ:**
- [ ] মডেল রাউটার কল (base URL, key, fallback chain, ৪২৯ cooldown)
- [ ] Streaming উত্তর + tool call ব্লক (bash/read/write/edit/search/fetch)
- [ ] Permission গেট: allow/ask/deny কার্ড + নোটিফিকেশন থেকে Approve/Deny
- [ ] Session save/resume/export; Send → Stop টগল
- [ ] Slash command: `/init`, `/undo`, `/redo`, `/share`, `/connect` + নিজের command ফোল্ডার
- [ ] Snapshot ও undo (ফাইল পরিবর্তন ফেরানো)

**গ্রহণযোগ্যতা:** প্রম্পট "projects/test-এ একটি hello.txt বানাও" শেষ থেকে শেষ চলে — ফাইল তৈরি হয়, diff দেখা যায়, undo ফেরায়; key fail করালে fallback প্রোভাইডারে যায়; অ্যাপ মাঝপথে kill করলে Resume কাজ করে।

## Phase 5 — IDE workspace

**কাজ:**
- [ ] ফাইল ট্রি (new/rename/delete/refresh) + প্রজেক্ট search
- [ ] এডিটর: ট্যাব, লাইন নম্বর, syntax highlighting, auto-save
- [ ] Diff review পাতা: unified/split, প্রতি hunk Accept/Reject, Accept all / Undo all
- [ ] টার্মিনাল প্যানেল এমবেড (pty) — পূর্ণাঙ্গ UI phase 6-এ
- [ ] প্যানেল resize/collapse; ফোনে এক প্যানেল একসময়ে

**গ্রহণযোগ্যতা:** ১,০০০ ফাইলের প্রজেক্ট খুলে ট্রি/এডিটর জমে না (fast mode); diff থেকে reject করলে ফাইল আগের অবস্থায় ফিরে; মোবাইল লেআউট (৩৭৫px) পরীক্ষা পাস।

## Phase 6 — পূর্ণাঙ্গ টার্মিনাল

**কাজ:**
- [ ] Toolchain বান্ডিল: bash/git/coreutils মূল APK; python/node মডিউল (Feature Delivery)
- [ ] pty সেশন (JNI), মাল্টি-ট্যাব, split view, ফন্ট সাইজ, অতিরিক্ত key row
- [ ] Agent-এর কমান্ড চালানো এই একই স্তরে (সব `permissions.json` নিয়মে)
- [ ] টার্মিনাল session প্রজেক্টের `.codingagent/`-এ জমা

**গ্রহণযোগ্যতা:** টার্মিনালে `git clone`, `python script.py`, `node app.js` চলে; agent নিজে একই কমান্ড permission ask দেখিয়ে চালায়; ৫টি ট্যাব খুললেও মেমরি সীমার ভেতরে।

## Phase 7 — Browser subagent (প্রধান প্রায়োরিটি)

**কাজ:**
- [ ] WebView + CDP websocket সংযোগ (DOM পড়া, click/type/JS, স্ক্রিনশট)
- [ ] Action log + প্লেব্যাক (open/click/type/extract ধাপে ধাপে জমা, আবার চালানো যায়)
- [ ] Captured APIs প্যানেল: network রিকোয়েস্ট তালিকা (URL/method/status) + ফাইলে সেভ/প্রজেক্টে ইমপোর্ট
- [ ] অনুমোদন কার্ড: submit form/login আগে ask; payment/delete ডিফল্ট deny; পাসওয়ার্ড masked
- [ ] Take over / নিয়ন্ত্রণ ফেরত; প্রজেক্ট-ভিত্তিক cookies
- [ ] ভারী পেজে light মোড (image-off)

**গ্রহণযোগ্যতা:** ডেমো প্রম্পট "site খুলে ফর্ম পূরণ করে submit-এর আগে অনুমোদন নাও" — পুরো চলে; একটি সাইট ব্রাউজ করে Captured APIs তালিকা ফাইল হয়; ইচ্ছাকৃত WebView ক্র্যাশ দিলে অ্যাপ টিকে থাকে ও browser পুনরায় চালু হয়।

## Phase 8 — Setup উইজার্ড, Permission ও Health check

**কাজ:**
- [ ] ৫-ধাপ উইজার্ড (Storage → Engine → Router → অনুমতি → Health check)
- [ ] Permission Health Check স্ক্রিন (চিপ + Enable deep-link + Check now)
- [ ] Notification/storage অনুমতি প্রবাহ; অ্যাপ খোলার সময় নীরব চেক + টপবার লাল ডট
- [ ] App lock (PIN/বায়োমেট্রিক)
- [ ] খালি অবস্থার কার্ডগুলো (permissions নেই, storage লেখা যায় না, safe mode)

**গ্রহণযোগ্যতা:** নতুন ইনস্টল → উইজার্ড → সব সবুজ → Projects; storage অনুমতি না দিলে উইজার্ড লাল দেখায় ও Enable সিস্টেম পাতায় নেয়; অ্যাপ লক চালু হলে প্রতি খোলায় চায়।

## Phase 9 — বাকি ফিচার (একসাথে ছোট ছোট কাজ)

**কাজ:**
- [ ] History পাতা: session তালিকা, search, filter, resume, export
- [ ] GitHub sync: connect, pull, commit+push, প্রজেক্ট branch, conflict দেখানো
- [ ] Secret guard: মডেলে পাঠানোর আগে ও push-এর আগে স্ক্যান (৩ অপশন কার্ড)
- [ ] Usage tracker + Settings → Usage; prompt/snippet লাইব্রেরি (`#` ডাকা)
- [ ] Share-to-agent, Open-with ফাইল সংযোগ, voice input, ছবি attach
- [ ] i18n bn/en + dark/light থিম; General settings পাতা

**গ্রহণযোগ্যতা:** `.env`-সহ repo push-এ guard আটকায়; ভাষা বদল সাথে সাথে সব লেখায় লাগে; share sheet থেকে টেক্সট session-এ পৌঁছায়; সব পাতা বাংলা ও English-এ ভালো দেখায়।

## Phase 10 — শক্ত করা ও প্রকাশ (hardening & release)

**কাজ:**
- [ ] ক্র্যাশ ম্যাট্রিক্স: ১ ঘণ্টা monkey, দ্রুত ১০০ অপারেশন, কম RAM (অন্য ভারী অ্যাপ পাশে), ব্যাকগ্রাউন্ডে ২৪ ঘণ্টা, Doze, রিবুট-লুপ পরীক্ষা — শূন্য ক্র্যাশ
- [ ] পারফরম্যান্স টার্গেট: cold start ৩ সেকেন্ডের নিচে, সাধারণ ব্যবহারে মেমরি ৩৫০ MB-র নিচে, এডিটর টাইপিং latency অদৃশ্য
- [ ] Resume পরীক্ষা: কাজের মাঝে force-kill ১০ বার — ১০ বারই সঠিক Resume
- [ ] R8/ProGuard, release signing, Play listing (privacy policy সহ), internal testing track
- [ ] Backup/restore পরীক্ষা নতুন ডিভাইসে

**গ্রহণযোগ্যতা:** উপরের সব পরীক্ষার লগ আছে ও শূন্য ক্র্যাশ; internal track-এ ইনস্টল-চালু-কাজ পুরো চক্র চলে।

---

## পুরো অ্যাপের Definition of Done

- ১০ ধাপের সব গ্রহণযোগ্যতা পরীক্ষা পাস এবং প্রমাণ (log/স্ক্রিনশট) সংরক্ষিত
- ব্যাকগ্রাউন্ডে ২৪ ঘণ্টা কাজ + Resume — কোনো ডেটা হারায় না
- বাংলা ও English দুই ভাষাতেই পূর্ণাঙ্গ; ফোন ও ট্যাব দুই লেআউটেই ব্যবহারযোগ্য
- Play-র নীতির সাথে কোনো বিরোধ নেই (রাতারাতি ডাউনলোড করা executable কোড নেই)
- master doc v2.2-এর সব ফিচার হয় তৈরি, হয় roadmap-এ স্পষ্ট বাদ (কোনটাই "চুপচাপ নেই" নয়)
