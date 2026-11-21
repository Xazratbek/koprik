# Sinov jurnali

Har bosqichning qabul sinovlari natijasi shu yerga yoziladi: nima ishladi, nima ishlamadi, nima hali sinalmagan.

Sinov kompyuteri: MacBook Pro, Apple M2 Pro, 16 GB, macOS 27.2.1, Rosetta 2 o'rnatilgan.

## 1-bosqich. Yadro (`KoprikKit` + `koprik` CLI)

### 2026-11-17: kod va avtomatik testlar

| Tekshiruv | Natija |
|---|---|
| `swift build` | o'tdi |
| `swift test`: 72 test, 18 to'plam | hammasi o'tdi |

Avtomatik testlar qamraydi: muhit quruvchi, sozlamalar qatlamlari, dvigatel o'rnatish, yuklab olish, bottle yaratish/nusxalash/snapshot/tiklash, Wine jarayoni va log, VDF/ACF o'qish, `.lnk` o'qish, Windows yo'llari, PE fayl (haqiqiy `notepad.exe` dan import jadvali va ikonka), log tahlilchisi, `.app` launcher, retseptlar, dasturlar do'koni, grafika backendini almashtirish (fayllar to'g'ri almashadi va Wine'ning o'z nusxalari qaytadi).

### 2026-11-17: go/no-go sinovlari haqiqiy dvigatel bilan

Dvigatel: `frankea/winecx-gptk` `runtime-v4.8.3` (Wine 11.19, DXMT 0.80, DXVK 1.10.3, MoltenVK 1.4.2). Yuklab olish 479 MB, sha256 mos keldi, diskda 1.3 GB.

| # | Sinov | Natija |
|---|---|---|
| 1 | `koprik bottle create test && koprik run test notepad` oyna ochadi | **o'tdi.** "Untitled - Notepad" oynasi chiqdi |
| 2 | 7-Zip o'rnatuvchisi `/S` bilan o'rnatiladi | **o'tdi.** 7.8 soniya, `C:\Program Files\7-Zip` to'ldi, Start Menu yorliqlari paydo bo'ldi, kutubxona ularni o'zi topdi |
| 3 | Steam o'rnatiladi va do'kon sahifasi chiziladi | **o'tdi, DXVK bilan.** Batafsil quyida |
| 4 | DX11 o'yin DXMT bilan; DX12 o'yin D3DMetal bilan | **DX11 o'tdi** (Brawlhalla, DXMT). DX12: GPTK import qilinmagan, sinalmadi |
| 5 | Backend almashtirish mexanizmi | **aniqlandi.** Quyida |

### 5-sinov: backend qanday almashadi

Dvigatel ichini ko'rib va frankea/Whisky manbasini o'qib aniqlandi:

- DXMT va DXVK oddiy Windows DLL'lari (`Libraries/DXMT/x64`, `Libraries/DXVK/x64`). Ular bottle'ning `system32`/`syswow64` papkasiga nusxalanadi va `WINEDLLOVERRIDES` bilan tanlanadi (`dxgi,d3d10core,d3d11=n,b`, DXMT uchun yana `winemetal=b`).
- D3DMetal dvigatelning o'ziga o'rnatiladi: GPTK'dagi DLL'lar Wine'ning `x86_64-windows` dagi Direct3D DLL'lari o'rniga, `x86_64-unix/{d3d10,d3d11,d3d12,dxgi}.so` esa `../../external/libd3dshared.dylib` ga simvolik havola (nusxa emas). Dvigatel ichidagi `lib/external/README` shuni yozadi.
- wined3d: Wine'ning o'z DLL'lari va `WINED3DMETAL=0`.
- DXMT va DXVK bir xil fayl nomlarini ishlatgani uchun bir bottle'da bir paytda bittasi turadi. `Graphics.prepare` ishga tushirishdan oldin fayllarni almashtiradi (faqat mazmuni farq qilsa yozadi).

### 3-sinov: Steam

| Backend | Natija |
|---|---|
| DXMT | Steam ishga tushadi, lekin `steamwebhelper` (Chromium) GPU jarayoni 2 daqiqa osiladi, keyin oyna **qop-qora**. Log: `CreateSwapChain: cross-process swapchain not supported yet` (DXMT boshqa jarayon oynasiga chiza olmaydi) |
| DXMT + `-cef-disable-gpu` | oyna 12 s da chiqadi, lekin baribir qora |
| wined3d | 6 s da chiqadi, qora. Chromium log: `link failed but did not provide an info log` (sheyder bog'lanmadi) |
| **DXVK** | **15 s da chiqadi, to'liq chiziladi**: kirish oynasi, QR kod, keyin do'kon va kutubxona |
| DXMT tizimda + DXVK faqat `steamwebhelper` yonida | oyna umuman chiqmadi (2 daqiqa) |

Xulosa va kodga kiritilgan o'zgarish: do'kon launcherlari (Steam, Epic, GOG Galaxy, Battle.net, EA, Ubisoft, Rockstar) "Auto" rejimida **DXVK** bilan ochiladi. Interfeysda sababi yoziladi.

Steam uchun qo'shilgan muhit: `STEAM_DISABLE_CEF_SANDBOX=1`, `CEF_DISABLE_SANDBOX=1`, `STEAM_RUNTIME=0`, `MTL_DEBUG_LAYER=0`, `GST_DEBUG=1` (frankea/Whisky bilan bir xil).

Foydalanuvchi o'z akkauntiga o'zi kirdi (parol Ko'prik orqali kiritilmaydi). Do'kon sahifasi, rasmlar, savat, yuklab olish paneli to'g'ri chizildi.

### Topilgan buglar

| # | Bug | Holat |
|---|---|---|
| B1 | Steam DXMT va wined3d'da qora oyna | DXVK sukut qilib tuzatildi |
| B2 | `steam.exe -shutdown` dan keyin bitta `steamwebhelper.exe` Wine loader qulfida osilib qoladi (`RtlpWaitForCriticalSection ... loader.c: loader_section wait timed out`), yangi Steam ishga tushmaydi | Launcher endi Steam'ni qayta ishga tushirishda shu jarayon qolsa butun bottle'ni (`wineserver -k`) to'xtatadi |
| B3 | Bepul o'yin uchun `appmanifest_*.acf` yozish yuklab olishni boshlamaydi: avval akkauntga litsenziya qo'shilishi kerak | `steam://install/<appid>` ishlatiladi |
| B4 | Bottle yaratish 95 soniya (`wineboot`) | Dvigatel+Windows versiyasi bo'yicha tayyor prefiks shabloni saqlanadi, keyingi bottle APFS klon bilan **0.42 s** da yaratiladi |
| B5 | `gldriverquery.exe` `SDL2.dll` topa olmaydi | zararsiz: Steam'ning OpenGL tekshiruvi, Steam ishlashiga ta'sir qilmaydi |

| B6 | Steam orqali (`-applaunch`) ochilgan o'yin ishlab turgan Steam'ning muhiti va DLL'larini oladi, o'yin uchun tanlangan sozlamalar ishlamaydi | Steam o'yinlari endi o'yin `.exe` sidan `SteamAppId` bilan to'g'ridan-to'g'ri ochiladi |
| B7 | `koprik run --detach` bilan ochilgan Wine terminal jarayon guruhida qoladi: terminal yopilsa Steam va o'yin ham o'ladi | Wine `posix_spawn` + `POSIX_SPAWN_SETSID` bilan alohida sessiyada ochiladi |
| B8 | Steam overlay (ikkinchi Chromium) GPU jarayoni Wine'da yo'q `D3DKMTSetProcessSchedulingPriorityClass` ni chaqirib yiqiladi, keyin Steam "Stalled cross-thread pipe" bilan o'zini yopadi, keyingi o'yin `c0000409` bilan yiqiladi | Ko'prik Steam'ni ochishdan oldin `localconfig.vdf` da overlay'ni o'chiradi. Shundan keyin 6 marta ketma-ket ochish/yopish muammosiz |
| B9 | O'lgan server ortidan qolgan "yetim" Wine jarayonlari (`steam.exe` 123% CPU), `wineserver -k` ularni ko'rmaydi | `stopAll` ishchi papkasi bottle ichida bo'lgan jarayonlarni ham o'ldiradi (`lsof -d cwd`) |
| B10 | Bottle ishlayaptimi degan tekshiruv server soket faylining borligiga qaragan. Fayl o'lgan serverdan keyin ham qoladi, natijada Steam DXMT bilan ochilib qora oynada qotgan va akkauntga kirmagan | Soketga haqiqatan ulanib tekshiriladi |
| B11 | Yordamchi buyruqlar (`taskkill`, winetricks) MSync'siz ishga tushgan: `Server is running with WINEMSYNC but this process is not` | Yordamchilar bottle'ning sinxronizatsiya rejimini oladi |
| B12 | Unix yo'li bilan ochilgan `steam.exe` `ps` da `/Users/...` bo'lib ko'rinadi va tanilmagan, Steam 6 marta ochib yuborilgan | Steam Windows yo'li bilan ochiladi, `ps` tahlili Unix yo'lli `.exe` larni ham taniydi |
| B13 | Foundation `Process.waitUntilExit()` uzoq ishlaydigan CLI ichida qaytmay qolgan | `ProcessRunner` ham `posix_spawn` + `waitpid` ga o'tkazildi |
| B14 | Brawlhalla'ning `.exe` si 185 KB (Adobe AIR), 512 KB chegarasi uni o'tkazib yuborgan | O'yin papkasi nomiga mos `.exe` birinchi tanlanadi |
| B15 | `release.sh` qoldirgan Release nusxasi `koprik://` havolalarini o'ziga olgan | Skript oraliq nusxani ro'yxatdan chiqarib o'chiradi |

### 4-sinov: Brawlhalla (Steam, bepul, Adobe AIR, Direct3D 11)

O'rnatish: `steam://install/291550`, 1.53 GB, ~15 Mbit/s da 15 daqiqa. O'yin akkauntga kirdi, menyu, kunlik bonus, "Training Ground" to'g'ri chizildi. Anti-cheat ro'yxatida EAC "Supported", ProtonDB "Gold" (653 hisobot); ilova ikkalasini ham ko'rsatadi.

Yakuniy tartib (bitta buyruq yoki bitta Play tugmasi): Steam yopiq bo'lsa fonda (`-silent`, DXVK) ochiladi, akkauntga kirishi kutiladi, o'yin o'z papkasidagi DXMT DLL'lari bilan ochiladi. Steam'ning `system32` dagi DXVK'siga tegilmaydi.

| Holat | O'yin oynasi chiqishi |
|---|---|
| Steam yopiq, sovuq holat | 27 s (Steam ochilishi va kirishi bilan) |
| Steam ochiq | 11 s |
| O'yinni yopish (`koprik stop`) | 4.7-8 s, Steam ishlashda qoladi |

Backendlar solishtiruvi, bir xil menyu, Metal HUD (oyna fonda bo'lgani uchun o'yin FPS'ni 5-11 ga cheklagan, shuning uchun asosiy ko'rsatkich GPU vaqti va xotira):

| Backend | GPU xotira (Metal) | Ilova xotirasi | GPU vaqti/kadr | CPU |
|---|---|---|---|---|
| **DXMT** (sukut) | **77.9 MB** | **2.47 GB** | 0.57 ms | 40-120% |
| DXVK | 463.0 MB | 2.87 GB | 0.83 ms | 56-191% |
| wined3d | 164.2 MB | 2.55 GB | 0.45 ms, lekin FPS ikki baravar past | 123% |

Xulosa: DXMT GPU xotirasini DXVK'dan 6 baravar kam ishlatadi va GPU vaqti 31% kam, shuning uchun o'yinlar uchun sukut to'g'ri.

Hal qilinmagan:

- **Game Mode o'chiq** (HUD: "Game Mode Off", "Composited"). macOS Game Mode'ni faqat `LSSupportsGameMode` li `.app` bundle'ga beradi; bu dvigatelda Wine bundle'siz ishlaydi. Symlink orqali bundle sinab ko'rildi, ishlamadi (Wine o'zining haqiqiy yo'lidan qayta ishga tushadi). Yechim: Wine'ni bundle ichida yig'ish (9-bosqich).
- **Haqiqiy FPS** o'lchanmadi: o'yinni oldingi planga chiqarish foydalanuvchining ochiq oynasini almashtirib yuborardi.
- DX12 / D3DMetal: Game Porting Toolkit import qilinmagan.

### 2026-11-17 kech: FPS, kechikish, istalgan .exe

**FPS va klaviatura kechikishi (Brawlhalla, 4 kishilik jang, oyna oldinda):**

| Holat | FPS | Metal HUD |
|---|---|---|
| Boshlang'ich (foydalanuvchi o'lchagan) | 30-55 | Composited, Game Mode Off |
| `CaptureDisplaysForFullscreen=Y` (eksklyuziv to'liq ekran) | 89-111 | **Direct**, Game Mode Off |
| + Wine "Koprik Game.app" bundle ichidan | 88-110, menyuda 115 | **Direct, Game Mode On** |

- "Direct": kadr kompozitorsiz to'g'ridan-to'g'ri ekranga chiqadi. Bir kadrlik (8-16 ms) kechikish yo'qoladi.
- Game Mode: macOS faqat Launch Services'da `LSSupportsGameMode` li bundle sifatida tanilgan jarayonga beradi. Topilgan yo'llar: yuklovchiga joylangan plist ishlamadi (`bundleID=NULL`), symlink ham ishlamadi (Wine haqiqiy yo'lga qaytadi), hard link ham ishlamadi (`ntdll.so` topilmaydi). Ishlagan usul: `Contents/MacOS` = `x86_64-unix` ning APFS kloni, `x86_64-unix -> .` symlinki, Windows DLL papkalariga symlinklar, bundle ildizida `lib` elementlariga symlinklar. Bola jarayonlar (o'yin) ham shu yerdan ochiladi, chunki ntdll `wineloader` ni o'z papkasidan oladi.
- GPU har kadrga 0.35-0.42 ms sarflaydi, demak 110 FPS chegarasi Adobe AIR'ning Rosetta ostidagi asosiy oqimi (protsessor). 120 Hz ekranda o'yin 9.1 ms kadr oralig'ida barqaror turadi.

**Istalgan .exe (Chrome kengaytmasi ulanmagani uchun installerlar rasmiy manzillardan yuklandi):**

| Dastur | Natija |
|---|---|
| Notion (electron-builder NSIS, 119 MB) | Avval "Notion is running" bilan to'xtagan. Sabab: Wine'ning `powershell.exe` stub'i har doim 0 qaytaradi, installer esa PowerShell'dan "ilova ishlayaptimi" deb so'raydi. Stub sukut bo'yicha o'chirildi. Jim o'rnatish 10.6 s, kutubxonada avtomatik paydo bo'ldi. DXMT'da oyna bo'sh, DXVK'da to'g'ri; Chromium/Electron ilovalari endi avtomatik DXVK oladi |
| Zoom Workplace (182 MB) | `/silent` bilan 17 s da o'rnatildi, 9 s da ochildi, DXMT'da to'g'ri chizildi |

Topilgan qo'shimcha buglar: B16 Wine `find.exe` hech qachon moslik topmaydi (bu installerlar uchun muhim emas edi); B17 XcodeGen `entitlements` faylini `properties` berilmasa bo'sh qilib qayta yozadi, natijada Quick Look kengaytmasi sandbox'siz qolib yuklanmagan; B18 `codesign --deep` kengaytma entitlement'larini o'chiradi.

**Quick Look:** kengaytma ro'yxatdan o'tdi, `qlmanage -t` `.exe` uchun ikonka chizadi.

### 2026-11-17 kechqurun: DX12, havolalar, izolyatsiya

**DX12 / D3DMetal.** Foydalanuvchi Apple'dan "Evaluation environment for Windows games 4.0 beta 3" (26.6 MB) ni yukladi; `koprik engine import-gptk` 4 s da import qildi (Apple imzosi tekshirildi), "Koprik Game.app" qayta qurildi. Kichik bepul DX12 o'yin topilmagani uchun `scripts/dx12-test/dx12test.cpp` (mingw-w64 bilan yig'ilgan, qurilma + swapchain + har kadr tozalash) ishlatildi:

| Natija | |
|---|---|
| Adapter | "AMD Compatibility Mode" (D3DMetal), 12 GB |
| Maksimal daraja | Direct3D 12_2 |
| FPS (15 s) | o'rtacha 120.0, min 119.9, max 120.1 (120 Hz ekran) |
| Auto backend | D3DMetal ("The program uses Direct3D 12") |

**Havolalar (Notion login).** Wine'ning `start notion://...` buyrug'i HKCU'da ro'yxatdan o'tgan protokollarni topmaydi ("no application associated", B19). Ko'prik endi protokollarni registrdan o'qiydi, har bottle uchun `~/Applications/Koprik/Links/<bottle> Links.app` (AppleScript applet) yaratadi va ishlovchi buyruqni o'zi ishga tushiradi. Mac'da `open "notion://www.notion.so/koprik-link-test"` 13 s da `Notion.exe notion://www.notion.so/koprik-link-test` ni ochdi. Haqiqiy login foydalanuvchi akkaunti bilan sinalmagan.

**Izolyatsiya.** Oddiy bottle'da `cmd /c echo ... > Z:\Users\<u>\Desktop\...` Mac ish stoliga **yozdi** (xavf isbotlandi). Izolyatsiyalangan bottle (`sandbox-exec` + Seatbelt profili):

| Hujum | Natija |
|---|---|
| Ish stoliga yozish (Z: olib tashlangan) | yo'q |
| Ish stoliga yozish (Z: ataylab qaytarilgan) | **Access denied** |
| `Documents` dagi faylni o'qish | **Access denied** |
| Notepad, o'rnatuvchilar | ishlaydi |
| `Downloads` dan ochilgan `.exe` | bottle ichiga nusxalanib, "Sandbox" bottle'da ishladi |

Topilgan: B20 Seatbelt `/var` emas `/private/var` ni solishtiradi (profil yo'llari `realpath` dan o'tkaziladi); B21 sandbox'da yo'llar uchun metama'lumot o'qish ruxsati kerak, aks holda `could not load ntdll.so`; B22 `install.sh` ishlab turgan ilovani yopolmagan, eski kod havolalarga javob bergan.

**Notion: xira matn va sichqoncha/klaviatura kechikishi (2026-11-17).** Matn xira edi: Wine 1x chizar, macOS uni Retina ekranga 2x cho'zardi. Bottle'lar endi sukut bo'yicha `RetinaMode=Y`, `LogPixels=192` va shrift silliqlash bilan ishlaydi (`BottleConfig.highResolution`, bottle ishga tushganda qo'llanadi).

Kechikish ScreenCaptureKit o'lchagichi bilan o'lchandi: sichqoncha yon paneldagi qator ustiga olib borilgan paytdan hover rangi ekranda paydo bo'lguncha (12 urinish; 1 s dan oshganlari "qayd etilmagan" deb hisoblangan). Bottle nusxasida, foydalanuvchi ma'lumoti o'zgartirilmagan:

| Sozlama | Qayd etilgan | Median |
|---|---|---|
| DXVK, 1x | 5/12 va 8/12 (qolganlari 0.6-1 s+) | 32-41 ms |
| DXVK, Retina | 1/10 - 5/10 | o'lchab bo'lmaydi |
| `--disable-gpu` (dasturiy chizish) | 3/10 | 546+ ms |
| DXVK `maxFrameLatency=1` | 10/12 | 49 ms |
| `--in-process-gpu` | **12/12** | **38 ms** (20-61) |
| `--in-process-gpu` + Retina | **12/12** | **38 ms** (26-56) |

**Need for Speed: Most Wanted (2012), repack, izolyatsiyalangan bottle (2026-11-18).** Litsenziyasiz repack, shuning uchun avval tekshirildi: ClamAV (3.6 mln imzo) va o'z YARA qoidalarimiz (mayner, stealer, RAT, avtoyuklash) bilan o'rnatuvchi, uning ichidagi 29 fayl (`innoextract`) va o'rnatilgan 2791 fayl. Bitta fayl topildi: `EA.Game.RegFix.exe` (UPX + AutoIt, ClamAV `Win.Dropper.DarkKomet-9986221-0`). U o'rnatish paytida ishga tushmagan (EA registr kalitlarini Inno Setup o'zi yozgan), karantinga olindi. O'rnatish internetsiz (`--isolation full`) bajarildi: o'yin papkasidan tashqarida faqat ikkita yorliq yozildi, Run/RunOnce/xizmat/vazifa kalitlari yo'q, Wine jarayonlari uchun sandbox to'sig'i qayd etilmadi.

| O'lchov (1512x982, DXMT, Direct, Game Mode) | Natija |
|---|---|
| Menyu va videolar | 60.0 FPS (o'yinning o'z chegarasi), GPU 0.7 ms |
| Ochiq shahar, yuqori sozlamalar | 44.5-45.6 FPS, GPU 10.4 ms, asosiy oqim 97% (CPU, Rosetta) |
| Ochiq shahar, SSAO/motion blur/aks ettirish/LOD/VFX past, soya 1 | 56.1-56.6 FPS, GPU 7.5 ms |
| D3DMetal | ishlamaydi: o'yin 32-bit ("DirectX 10 or better graphics card is required") |
| DXVK | Vulkan istisnosi bilan yopiladi (32-bit, wow64) |

120 FPS bu o'yinda erishib bo'lmaydi: o'yin 60 da qulflangan (`VsyncInterval=0` ham o'zgartirmaydi), qulfni ochuvchi plagin faqat asl v1.5 `NFS13.exe` (13 684 056 bayt) bilan ishlaydi, repack'dagisi 14 544 896 bayt; ustiga ochiq shaharda protsessor ~56 FPS bilan chegaralaydi.

Topilgan va tuzatilgan: B25 Unicode bo'lmagan dasturlar matni buzilgan ("Ïðîâåðêà"): dastur/bottle uchun `language` (LANG/LC_ALL, ANSI kod sahifasi). B26 izolyatsiyalangan bottle tashqaridagi o'rnatuvchining faqat o'zini ko'chirardi, yonidagi arxivlarsiz repack ishlamasdi: endi dasturning o'z papkasi butunlay (APFS klon) ko'chiriladi. B27 D3DMetal 32-bit dasturlarni ishlata olmaydi: Auto ham, qo'lda tanlash ham 32-bitda DXMT'ga o'tadi. B28 Retina yoqiq bottle'da o'yin to'liq ekran uchun 3024x1964 ni tanladi, Wine ekrandan ikki baravar katta oyna ochdi va klaviatura o'yinga yetmadi: Retina endi "Automatic" (dasturlarda yoqiq, Direct3D/OpenGL o'yinlarida o'chiq). Sinov vositasi eslatmasi: DirectInput o'yinlari System Events tugmalarini emas, faqat HID darajasidagi `CGEvent` larni qabul qiladi.

**NFS: boshqaruv va saqlash (2026-11-18).** Foydalanuvchi WASD/Space ishlamayotganini aytdi. Tekshiruv: o'yin sarlavhasida `WINEDEBUG=+key` bilan W A S D Space Up yuborildi. HUD'siz hammasi Wine'ga yetdi, `--metal-hud` bilan D yutildi va undan keyingi tugmalar ham yetmadi. B32: Apple Metal HUD ilovaga Fn modifikatorli menyu qisqa tugmalarini qo'shadi (jurnalda "NSEventModifierFlagFunction specified to -setKeyEquivalentModifierMask"), macOS Fn'ni tashlab yuboradi va oddiy D HUD sozlamalar panelini ochib, klaviaturani o'yindan oladi. Ilovada HUD tugmasi va sozlamasi endi buni ogohlantiradi; o'ynash uchun HUD o'chiq bo'lishi kerak. 32-bitli DirectInput sinovi (`scripts/input-test/dinputtest.c`) ham shuni ko'rsatdi (`DIK` kodlari keladi, D'dan keyin fokus `#32769` ga o'tadi). Saqlash: `Documents/Criterion Games/.../Save/0/MUD.29.NFS13Save` yoziladi (sandbox ruxsat beradi), lekin o'yin progressni faqat prolog (birinchi poyga) tugagach saqlaydi; har safar oldin to'xtatilgani uchun boshidan boshlangan. FPS (ochiq shahar, protsessor cheklovi): MSync ~50, ESync ~45; MSync xatolari (`server_register_wait`) faqat o'yin majburan yopilganda yoziladi.

**O'z dvigatelimiz, engine-v0.1.0 (2026-11-18).** `.github/workflows/build-engine.yml` `macos-15-intel` da yig'di (`scripts/build-engine.sh`, dappermint/winecx `9f3f644`, Wine 11.19), 538 MB. Uch urinishda tuzatilgan: `wrc` `nls/locale.nls` ni topolmasdi (B29); `sfnt2fon` FreeType'siz yig'ilgan edi (B30); paketda Wine Mono va Gecko yo'q edi, har yangi bottle "Wine Mono Installer" oynasida to'xtardi (B31, skript endi Mono 11.3.0 va Gecko 2.47.4 ni qo'shadi). Mono/Gecko qo'shilgach: bottle 26 s da yaratildi, Notepad ochildi, NFS Most Wanted ochiq shaharda 54.9-56.0 FPS (tayyor winecx-gptk 4.8.3 da 56.1-56.6), Direct, Game Mode.

**DLSS MetalFX orqali (2026-11-18).** `--dlss` (ilovada "DLSS via MetalFX") o'yinning o'z DLSS chaqiruvlarini MetalFX'ga beradi (`DLSS.swift`, `docs/DLSS.md`). Kalitlar binarlardan o'qildi: D3DMetal 4.0b3 `D3DM_ENABLE_METALFX`, DXMT 0.80 `DXMT_ENABLE_NVEXT`. Kichik DLSS o'yini yo'qligi uchun `scripts/dlss-test/dlssprobe.c` (mingw-w64) o'yin DLSS taklif qilishdan oldin nimani tekshirsa, shuni tekshiradi. Sinov winecx-gptk 4.8.3 va `test` bottle'ning APFS klonida (`KOPRIK_HOME`), Steam ishlayotgan haqiqiy bottle'larga tegilmadi:

| Holat | DXGI adapter | NVAPI | NGX (`nvngx.dll` va `_nvngx.dll`) |
|---|---|---|---|
| D3DMetal, DLSS o'chiq | AMD 0x1002 | yuklanmaydi | yuklanmaydi |
| D3DMetal, DLSS yoqiq | NVIDIA 0x10de / 0x2684 | `NvAPI_Initialize` 0, "RTX 4090" | D3D11 va D3D12 `Init` 0x1, `GetCapabilityParameters` 0x1 |
| DXMT, DLSS o'chiq | Apple 0x106b "Apple M2 Pro" | yuklanmaydi | yuklanmaydi |
| DXMT, DLSS yoqiq | NVIDIA 0x10de | `NvAPI_Initialize` 0, "NVIDIA GeForce RTX 4090" | D3D11 `Init` 0x1, `GetCapabilityParameters` 0x1 |
| DXVK, `--dlss` | Apple | yuklanmaydi | yuklanmaydi ("DLSS needs D3DMetal or DXMT") |

D3DMetal NGX registr qiymatini (`NGXCore\FullPath`) o'zi yozadi va DLSS'siz ishga tushganda o'chiradi; DXMT yozmaydi, shuning uchun Ko'prik uni har DXMT DLSS ishga tushirishda yozadi. Haqiqiy DLSS o'yinida sifat va FPS hali o'lchanmagan. NFS Most Wanted (2012) DLSS'ni qo'llamaydi (`NFS13.exe` da NGX chaqiruvi yo'q), unda faqat DXMT'ning MetalFX spatial kattalashtirishi bor.

Topilgan va tuzatilgan: B33 DXMT'ning `nvapi64.dll` va `nvngx.dll` fayllarida Wine builtin belgisi bor; belgili fayl uchun Wine engine'dagi shu nomli builtin'ni oladi (`Graphics.builtinMarker` qoidasi), GPTK import qilingan engine'da bu Apple'ning `nvapi64.dll`i (o'zgarishdan oldingi holat alohida o'lchanmagan). Endi DXMT'niki belgisiz qo'yiladi va probe uni system32 dan yuklaganini ko'rsatdi. B34 DXMT'ning `nvapi64.dll`i NVEXT'siz chaqirilganda NULL manzilda yiqildi (probe, "Program Error" oynasi). Endi DLSS o'chiq bo'lsa `nvapi64=d`: NVIDIA kartasi yo'q kompyuterdagi kabi. B35 GPTK importi `nvapi64.dll` ni qo'shgan, lekin uning Unix yarmini (`nvapi64.so`) bog'lamagan, NVAPI ishlamasdi; Apple'ning `nvngx-on-metalfx.dll`i esa umuman ishlatilmasdi. `GPTKImporter.installDLSS` `nvngx.dll`, `_nvngx.dll` va `nvngx.so`, `_nvngx.so`, `nvapi64.so` havolalarini yaratadi (`libd3dshared.dylib` ga), avval import qilingan engine'larda birinchi DLSS ishga tushirishda. B36 GPTK olib tashlanganda Apple qo'shgan DLL'lar (`nvapi64.dll`, `nvngx-on-metalfx.dll`) qolib ketardi: endi import ro'yxati (`wine-originals/.gptk-added`) va Apple'ning yig'ish yo'li bo'yicha o'chiriladi.

**NFS: progress (2026-11-18, kechqurun).** Foydalanuvchi skrinshoti: o'yin saqlanmadan yuklandi, Ford Mustang, 18 400 SP, Interstate 92; intro qayta boshlanmadi. `Save/0/MUD.29.NFS13Save` (264 KB) bottle'dagi `save-backups/NFS-MW-2026-11-18` ga zaxiralandi. Sinov paytida o'yin fokusni yo'qotgach to'liq ekrandan oynaga o'tdi (1512x990, sarlavha bilan) va qayta kirib bo'lmadi: yashil tugma o'chiq (Wine uni faqat o'lchami o'zgaradigan oynalarga yoqadi), qayta faollashtirish va HID darajasidagi Cmd+Return (Wine'da Command = Alt, ya'ni Alt+Enter) ham qaytarmadi. DXMT `MakeWindowAssociation` bayroqlarini e'tiborsiz qoldiradi, ya'ni DXGI'ning Alt+Enter'i yo'q. `dxgi.handleAltTab` sukut bo'yicha o'chiq, DXMT logida to'liq ekrandan chiqish qayd etilmagan. Oynaga o'tishni o'yinning o'zi qilgan ko'rinadi. `config.NFS13Save` da to'liq ekran kaliti yo'q. Hozircha yechim: o'yindan chiqib qayta ishga tushirish (progress saqlanadi), o'ynayotganda Cmd+Tab qilmaslik. Fokusni sinov vositasi olgan: `open_application uz.koprik.game` har chaqiruvda bundle'ni faollashtiradi.

**NFS: 25 FPS gacha tushish (2026-11-18, kechqurun).** Foydalanuvchi o'yin silliq emasligini aytdi. FPS ekran rasmisiz `MTL_HUD_ENABLED=1 MTL_HUD_LOG_ENABLED=1` bilan o'lchandi: HUD har soniyada bottle logiga `metal-HUD: <kadrlar soni>,...,<kadr oralig'i ms>,<GPU ms>,...` qatorini yozadi. Downtown, avtoturargoh tomi, Mac tokda va batareyada bir xil: 24–25 FPS, GPU 13,9 ms, eng band oqim 61%. Batareya sabab emas edi (taxmin tekshirildi va rad etildi). Sabab: `config.NFS13Save` da sozlamalar 20:35 da ko'tarilgan (SSAO 2, MotionBlur 3, Reflection 2, LOD 2, VFX 2, fara soyalari). Ertalabki zaxiradagi qiymatlar qaytarilgach, o'sha joyda 34–43 FPS, GPU 9,4 ms, asosiy oqim 98% (protsessor/Rosetta chegarasi). Wine tomoni (MSync, xatolar) o'zgarmagan.

**Steam oynasi yopilmaydi (2026-11-18, B37).** Foydalanuvchi: "Ko'prik Game"ni yopsam ham qayta ochilib qolaveradi. Ko'prik ilovasi yopiq edi, Steam esa 13:02 dan beri ishlardi. Har Windows jarayoni Mac'da alohida "Ko'prik Game" ilovasi sifatida chiqadi, Steam oynasi esa `steamwebhelper.exe` jarayoni. Cmd+Q yoki Dock'dagi Quit faqat shu jarayonni tugatadi, oynasiz qolgan `steam.exe` esa uni bir soniyada qayta ishga tushiradi: `logs/steamui_html.txt` da "Restart webhelper process, counter 2" (bugun 16:21, 17:00, 18:13). `Steam/dumps` da webhelper crash dump'i yo'q, ya'ni bular yiqilish emas, yopish edi. Tuzatish: Steam bilan birga Ko'prik'ning o'zi (ilova yoki CLI, `watch-steam-window <bottle papkasi>`) alohida jarayonda ishga tushadi (`SteamWindowWatcher`, bottle'dagi `.steam-window-watch.lock` bitta qoldiradi). Logda yangi "Restart webhelper process" chiqsa va yangi `crash_steamwebhelper*` dump bo'lmasa, Wine'ning `tasklist` i bilan bottle'da Steam va Wine fon jarayonlaridan boshqa hech narsa yo'qligini tekshiradi (o'yin bo'lsa Steam'ga tegilmaydi), keyin `steam.exe -shutdown` beradi. 20 s gacha kutadi, so'ng `wineserver -k` (B2: webhelper osilib qolishi mumkin, Steam service ham qoladi). Bottle to'xtagach 30 s o'tib kuzatuvchi ham chiqadi. Haqiqiy sinov (shu Steam bottle, Dock'dagi Quit bilan bir xil `NSRunningApplication.terminate()`): 18:27:54 yopildi, Steam oynani 18:27:55 da qayta ochdi, kuzatuvchi shu soniyada sezdi, 18:28:04 da Steam jarayonlari tugadi, "Ko'prik Game" ilovalari 0 ta, kuzatuvchi 18:28:35 da chiqdi. Oyna ~2 s ko'rinib yo'qoladi. Sinalmagan: o'yin ishlab turganda Steam qolishi (faqat unit test), webhelper haqiqatan yiqilganda dump nomi.

**Loglar diskni to'ldiradi (2026-11-18, B38).** Steam bottle'ining loglari o'nlab GB ga yetdi; bottle o'chirilgach ular ham ketdi, lekin kodda chegara yo'q edi. Har ishga tushirishning bitta logi bor va u ishga tushirgan hamma dastur (Steam o'yinlari ham) shu faylga yozadi; ba'zilari bir xil xatoni har kadrda takrorlaydi (NFS: MSync `server_register_wait`, bir seansda ~2 MB). Tuzatish: `WineRunner` loglarni `O_APPEND` bilan ochadi, shuning uchun log dastur yozib turganda ham qisqartirilsa, keyingi yozuv yangi oxiriga tushadi (oddiy offset bilan qisqartirishdan keyin nol baytli bo'shliq qolardi). `LogLimit`: 50 MB dan oshgan log butun qator chegarasida birinchi 5 MB gacha qisqartiriladi va qancha tashlangani yoziladi; papka 200 MB dan oshsa, eng eskilari o'chiriladi (oxirgi bir soatda yozilganlar bundan mustasno, ular hali ochiq bo'lishi mumkin). Qisqartirishni B37 dagi kuzatuvchi bajaradi: u endi `BottleWatcher` (`watch-bottle`), faqat Steam bilan emas, har ishga tushirishda boshlanadi va har 2 soniyada loglarni o'lchaydi. Ishga tushirish oldidan ham `LogLimit` bir marta ishlaydi. Haqiqiy sinov: NFS bottle'da `notepad` `WINEDEBUG=+relay` bilan 4 soniyada 48 MB yozdi (~13 MB/s), log 66 MB da qisqartirildi ("61 MB ... dropped"), keyin ~5 MB atrofida qoldi. Qisqartirishdan keyin 1585 qator to'g'ri qo'shildi, faylda nol bayt 0 ta. Bottle to'xtatilgach kuzatuvchi o'zi chiqdi. Qamrab olinmagan: Steam'ning o'z loglari (`Steam/logs`, `cef_log.txt`), ularni Steam o'zi yozadi.

**To'liq ekranga qaytish (2026-11-18, B39).** NFS fokusni yo'qotgach ramkali oynaga o'tadi (`WS_CAPTION`, style `14ca0000`) va qaytmaydi. Wine'ning Mac drayveri yashil tugmani va macOS to'liq ekranini faqat o'lchami o'zgaradigan oynalarga (`WS_THICKFRAME` yoki `WS_MAXIMIZEBOX`) beradi. Tuzatish: kichik Windows yordamchi dastur (`scripts/fullscreen-helper/koprik-fullscreen.c`, mingw-w64, 17 KB, KoprikKit resursi sifatida ilovada keladi). U dastur nomi bo'yicha eng katta oynani topadi, ramkasini olib tashlaydi (`WS_POPUP`) va displey o'lchamiga yoyadi, xuddi o'yin birinchi ochilgandagi kabi. Wine bunday oynani to'liq ekran deb ko'radi va bottle'da exclusive rejim yoqilgan bo'lsa, displeyni egallaydi. Izolyatsiyalangan bottle Ko'prik papkasini o'qiy olmaydi, shuning uchun yordamchi `C:\windows\koprik-fullscreen.exe` ga nusxalanadi. Ishga tushirish: ilovada dastur inspektoridagi "Full Screen" tugmasi, menyu satridagi ro'yxatdagi tugma, o'yin oldinda turganda ⌃⌘F (`FullScreenHotKey`; Carbon hotkey faqat Windows dasturi oldinda bo'lganda ushlanadi), CLI'da `koprik fullscreen <bottle> <dastur>`. Topilgan: izolyatsiyalangan bottle'ning Wine jarayonlari sandbox ichida bo'lgani uchun `NSRunningApplication.bundleIdentifier` nil qaytaradi, shu sabab o'yin `Koprik Game.app/Contents/MacOS/` yo'li bo'yicha ham taniladi. Haqiqiy sinov (NFS, tashqi 1920x1080 monitor): oyna 1772,30 1512x1010 ramkali holatdan 1512,0 1920x1080 ga, chegarasiz, `CGShieldingWindowLevel` ga o'tdi. Wine ikkala displeyni ham egalladi (asosiy ekranda qora qoplama). ⌃⌘F o'yin oldinda turganda yordamchini ishga tushirdi. Sinalmagan: ⌃⌘F aynan ramkali holatdan (o'sha paytda o'yin allaqachon to'liq ekranda edi); bir displeyli Mac.

**Sniper Ghost Warrior 3 (2017, CryEngine, 64-bit DX11), Decepticon repack, `--isolation full` (2026-11-21, B40, B41).** Avval tekshirildi: ClamAV (3.6 mln imzo) va YARA qoidalari bilan `Setup.exe`, o'rnatuvchining 34 ta yordamchi fayli (`unarc.dll`, `ISDone.dll`, `XTool.exe`, `cls-lolz_x64.exe` va boshqalar) va o'rnatilgan 13 ta exe/dll: hech narsa topilmadi. `innoextract` bu Inno Setup 5.4.3 ee1 ni o'qiy olmadi. O'rnatish `/SILENT /LOG` bilan bajarildi. Repack faqat `taskkill /IM utorrent.exe` (qBittorrent, MediaGet, BitComet ham) ishga tushirdi. Bottle ichida bu Mac dasturlariga yetmaydi. O'yin papkasidan tashqarida faqat yorliqlar, uninstall va GOG kalitlari yozildi; Run/RunOnce, xizmat va vazifa qo'shilmadi. 37 GB arxivdan 57 GB o'yin ~25 daqiqada ochildi.

O'rnatuvchidagi to'siqlar: (1) skin (`isskin.dll`) `MFC42.DLL` ni talab qiladi, Wine'da yo'q. DLL Microsoft'ning `VC6RedistSetup_deu.exe` paketidan (winetricks kutgan SHA-256) `cabextract` bilan Mac tomonda ajratib `syswow64` ga qo'yildi, Wine ishga tushirilmadi. (2) **B40**: Unarc "-11" (yozish xatosi, "archive data corrupted"). Sabab: Ko'prik CLI agent terminalidan ishga tushirilgan, u `NoDefaultCurrentDirectoryInExePath=1` ni eksport qiladi. Wine buni Windows kabi o'qiydi va nomi bilan ishga tushirilgan dasturni joriy papkadan qidirmaydi (`RtlGetExePath`), shu sababli `xtool.exe decode - -` topilmadi. Tuzatish: `WineEnvironment` bu o'zgaruvchini xost muhitidan olib tashlaydi. Adashtiruvchi iz: logdagi ~560 ta `allocate_virtual_memory out of memory` qatori FreeArc'ning bo'sh manzil maydonini o'lchash sinovlari (VirtualAlloc ikkilik qidiruvi), xato emas. `Setup.tmp` ga LAA bayrog'ini qo'yish esa bu sinovni cheksiz siklga tushirdi; kerak emas. (3) Oxirida `_Redist\dxwebsetup.exe` (internetdan yuklovchi DirectX) internetsiz bottle'da yiqildi; o'yinga kerak emas.

**B41**: o'yin exe'si (`SGW3.exe`) Direct3D'ni import qilmaydi, uni `CryRenderD3D11.dll` ish vaqtida yuklaydi (u ham d3d11 ni import qilmaydi). Ko'prik o'yinni oddiy dastur deb, Retina'ni yoqdi va o'yin 3024x1964 da chizdi. Tuzatish: exe yonida nomida "render" bo'lgan DLL yoki `UnityPlayer.dll` bo'lsa, dastur o'yin hisoblanadi (`Launcher.rendererModules`). Faqat nomi hisobga olinadi: bu DLL'larni import bo'yicha tahlilga qo'shish backend'ni wined3d'ga o'tkazdi, chunki zaxira `CryRenderOpenGL.dll` opengl32 ni import qiladi. Retina o'chiq bo'lsa ham o'yin borderless rejimda 3024x1964 ni tanladi va oyna ekrandan ikki baravar katta bo'ldi. Bu o'yin konfigida hal qilindi: `GameSDK\game.cfg` ga `r_Width = 1512`, `r_Height = 982`.

Grafika: DXMT bu o'yinda Metal xotirasini oqizadi: 30 s ichida 0.8 GB dan 60 GB ga, `MTLCommandBufferErrorDomain Code=8 Insufficient Memory`, 20 GB swap. Natijada qotishlar, geometriya (tosh) va teksturalar yo'qoladi, qo'llar shaffof ko'rinadi. D3DMetal (GPTK 4.0b3): Metal 2.7-2.95 GB da barqaror. 1512x982, sys_spec 2: menyu ~111 FPS, ochiq dunyo 70-85 FPS, og'ir sahnalarda 34 gacha, GPU ~81% band.

Kiritish: DirectInput sichqonchasi (`DISCL_NONEXCLUSIVE|DISCL_FOREGROUND`) tugmalarni to'g'ri oladi (`+dinput` trace: chap offset 12, o'ng offset 13). Trackpad'da o'ng tugmani (optika) bosib turib chap tugmani bosib bo'lmaydi. Agent terminalidan ishlagan event tap yordamchilari sinaldi, Ko'prik'ka qo'shilmagan: o'ng tugmani almashtirish (ikki barmoq bilan bosish optikani ochadi va yopadi) va Z ni chap tugmaga aylantirish. Optika ushlab turilganda Z otdi. Sandbox'dagi o'yin jarayonini `NSRunningApplication.activate` oldinga chiqara olmaydi va `postToPid` bilan yuborilgan tugmalarni o'yin fonda olmaydi. Topilgan, tuzatilmagan: `koprik run <bottle> <exe yo'li>` o'sha exe uchun saqlangan dastur sozlamasini (`backend: d3dmetal`) qo'llamadi va DXMT'ni tanladi. Foydalanuvchi o'yinni o'chirtirdi.

B24: Chromium GPU jarayoni bilan pipe orqali gaplashadi, Wine'da har xabar wineserver orqali o'tadi va ba'zilari bir soniyadan ko'p kutadi. Ko'prik endi Chromium/Electron dasturlariga `--in-process-gpu` beradi (`Launcher.chromiumArguments`). Foydalanuvchining o'z Notion'ida: 12/12, median 38 ms.

### Unumdorlik o'lchovlari

| O'lchov | Qiymat |
|---|---|
| Bottle yaratish, birinchi marta (`wineboot --init`) | 57-95 s |
| Bottle yaratish, shablondan | 0.42 s |
| Notepad oynasi chiqishi (sovuq bottle) | 7 s |
| 7-Zip jim o'rnatish | 7.8 s |
| Steam kirish oynasi chiqishi (DXVK) | 6-15 s |
| Steam yuklab olish tezligi | ~15 Mbit/s (internetga bog'liq) |
| Bo'sh bottle hajmi | 622 MB (klonlar diskda joy egallamaydi) |
