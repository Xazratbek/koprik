# NVIDIA DLSS

Holati: 2026-11-18. Belgilar: `[NV]` NVIDIA manbasi, `[3P]` uchinchi tomon manbasi, `[tasdiqlanmagan]` manbalar bir-biriga zid yoki birlamchi manba topilmagan.

## 1. Ta'rif

DLSS (Deep Learning Super Sampling) NVIDIA'ning sun'iy intellektga asoslangan render texnologiyalari to'plami. Asosiy g'oya: o'yin kadrni past o'lchamda chizadi, neyron tarmoq esa oldingi kadrlardagi ma'lumot yordamida uni yuqori o'lchamga tiklaydi. Kerak bo'lsa, chizilgan kadrlar orasiga yangi kadrlar ham yaratadi. Natija: GPU kamroq piksel hisoblaydi, FPS oshadi, tasvir sifati esa native o'lchamga yaqin, ba'zan undan yaxshiroq qoladi.

Hisob-kitob neyron tarmoq bilan GeForce RTX kartalaridagi Tensor yadrolarida bajariladi. Shuning uchun DLSS faqat NVIDIA RTX GPU'larida ishlaydi.

Bugun "DLSS" nomi bir nechta alohida funksiyani o'z ichiga oladi `[NV]`:

| Funksiya | Nima qiladi |
|---|---|
| Super Resolution (SR) | Past o'lchamda chizilgan kadrni yuqori o'lchamga tiklaydi (upscaling) |
| DLAA (Deep Learning Anti-Aliasing) | Xuddi shu model, lekin native o'lchamda: kattalashtirmaydi, faqat qirralarni silliqlaydi (TAA o'rniga) |
| Ray Reconstruction (RR) | Ray tracing shovqinini tozalaydi: qo'lda sozlangan denoiser'lar o'rniga bitta AI model |
| Frame Generation (FG) | Ikki chizilgan kadr orasiga bitta AI kadr qo'shadi |
| Multi Frame Generation (MFG) | Har chizilgan kadrga 3 tagacha (keyinroq 5 tagacha) AI kadr qo'shadi |
| Dynamic Multi Frame Generation | Kadr ko'paytirish koeffitsientini monitor chastotasiga qarab o'zi tanlaydi |
| DLSS 5 Neural Rendering | Dvigatel chizgan kadr ustidan yakuniy neyron o'tish: yorug'lik va materiallarni realistikroq qiladi |

## 2. Versiyalar tarixi

| Versiya | Sana | Asosiy o'zgarishlar |
|---|---|---|
| DLSS 1.0 | 2019 fevral | Har o'yin uchun alohida o'qitilgan tarmoq (birinchisi Battlefield V). Sifati past edi, xiralik ko'p bo'lgan `[3P]` |
| DLSS 2.0 | 2020 mart-aprel `[tasdiqlanmagan: oy]` | Umumiy, o'yinga bog'liq bo'lmagan temporal model. Har o'yinni alohida o'qitish shart bo'lmay qoldi. Bugungi DLSS'ning asosi `[3P]` |
| DLSS 2.x | 2020-2022 | Model yaxshilanishlari, DLL'ni almashtirib yangilash mumkin bo'ldi |
| DLSS 3 | 2022 sentyabr | Frame Generation. Faqat RTX 40 (Ada): kartadagi Optical Flow Accelerator kerak edi `[3P]` |
| DLSS 3.5 | 2023 sentyabr | Ray Reconstruction. RTX 20 va undan yangi kartalarda ishlaydi `[3P]` |
| DLSS 4 | 2025 yil 6 yanvar (CES) | Multi Frame Generation: har chizilgan kadrga 3 tagacha qo'shimcha kadr (4X). Transformer modeli: CNN'dan ikki barobar ko'p parametr. FG modeli 40% tezroq va 30% kam VRAM ishlatadi. RTX 50'da apparat flip metering. Chiqqan kuni 75 ta MFG o'yini `[NV]` |
| DLSS 4.5 | 2026 yil 5 yanvar (CES) | 2-avlod transformer SR: birinchi transformerdan 5 barobar ko'p hisob. RTX 40/50'da FP8 tufayli inference tezligi 2 barobar. Dynamic MFG va 6X rejim (har chizilgan kadrga 5 ta AI kadr), faqat RTX 50 `[NV]` |
| DLSS 5 | 2026 yil 16 mart e'lon qilindi (GTC), sentyabrdan o'yinlarda | "3D-Guided Neural Rendering". Faqat RTX 50 va NVIDIA "RTX Spark" deb atagan qurilmalar `[NV]`. Birinchi o'yin NBA 2K27 (sana: 3 yoki 22 sentyabr `[tasdiqlanmagan]`) |

DLSS 4.5 haqida NVIDIA da'volari `[NV]`:
- 4X'dan 6X'ga o'tish 4K path tracing'da 35% gacha qo'shimcha FPS beradi.
- RTX 5080 Black Myth: Wukong'da (4K, path tracing, 6X) 246 FPS gacha ko'rsatadi.
- Super Resolution 400 dan ortiq o'yin va ilovada bor.

DLSS 5 haqida keyingi ma'lumotlar (NVIDIA'ga tayangan matbuotdan):
- Mart oyidagi namoyishdan 10 barobar tezlashgan, keyin yana 2 barobar.
- Oktyabr 2026 yangilanishida parametrlar 24% kamaygan (~118 mln), 4K'da VRAM 20% kamaygan.

2026 yil oktyabrda 6X MFG Portal with RTX (21 oktyabr) va Half-Life 2 RTX (23 oktyabr) o'yinlariga qo'shildi `[3P]`.

## 3. Qanday ishlaydi

### 3.1. Super Resolution: past o'lchamdan yuqori o'lchamga

Oddiy kattalashtirish (bilinear, FSR 1 kabi spatial usullar) faqat bitta kadrga qaraydi. Unda yo'q detalni "o'ylab topa" olmaydi, faqat silliqlaydi yoki o'tkirlaydi. DLSS esa **temporal**: har kadrda boshqa sub-piksel nuqtalardan namuna oladi va ularni vaqt bo'yicha yig'adi.

1. **Jitter.** O'yin kamerani har kadrda piksel ichida kichik miqdorga siljitadi (Halton kabi ketma-ketlik bilan). Shu sababli ketma-ket kadrlar bitta pikselning turli nuqtalarini "ko'radi".
2. **Kirish ma'lumotlari.** O'yin har kadrda DLSS'ga quyidagilarni beradi (DLSS dasturlash qo'llanmasidagi standart kirishlar):
   - past o'lchamdagi rangli kadr (jitter bilan chizilgan);
   - harakat vektorlari (motion vectors): har piksel oldingi kadrdan qayerga siljigani;
   - chuqurlik buferi (depth);
   - jitter siljishi qiymatlari;
   - ekspozitsiya (yorqinlik) qiymati;
   - ixtiyoriy maskalar: shaffof va "reaktiv" joylar (zarrachalar, olov, shisha), ular uchun tarix kamroq ishlatiladi.
3. **Tarixni qayta proyeksiyalash.** Oldingi chiqish kadri harakat vektorlari bo'yicha joriy kadr holatiga siljitiladi.
4. **Neyron tarmoq qaror qiladi.** Har piksel uchun tarixdagi qaysi namunalarni ishlatish, qaysini tashlash kerakligini tanlaydi. Masalan, ob'ekt ochilib qolgan joyda yoki ob'ekt ostidan chiqqan fonda tarix noto'g'ri. Shundan keyin namunalarni birlashtiradi. Qo'lda yozilgan TAA buni oddiy qoidalar bilan qiladi, shuning uchun xiralik va "ghosting" (iz qolishi) ko'p bo'ladi. DLSS buni million-million kadrlarda o'qitilgan model bilan qiladi.
5. **Natija** yuqori o'lchamdagi kadr bo'ladi va keyingi kadr uchun tarixga yoziladi.

DLSS kadrlarni o'yin dvigatelining render jarayoni ichida, post-processing (blur, bloom va h.k.) va UI'dan **oldin** qayta ishlaydi. UI esa to'liq o'lchamda alohida chiziladi.

**CNN va transformer.**
- DLSS 2-3 konvolyutsion tarmoq (CNN) ishlatgan. CNN har pikselning yaqin atrofiga qaraydi.
- DLSS 4 vision transformer'ga o'tdi. U self-attention orqali butun kadr va bir necha kadr bo'ylab qaysi piksellar muhimligini baholaydi. Natijada harakatda detal yaxshiroq saqlanadi, ghosting va miltillash kamroq bo'ladi.
- Narxi: ko'proq hisob. DLSS 4 transformeri CNN'dan ikki barobar ko'p parametrga ega, DLSS 4.5 dagi 2-avlod transformer esa birinchisidan 5 barobar ko'p hisob talab qiladi `[NV]`.

### 3.2. DLAA

Xuddi o'sha model, lekin kirish va chiqish o'lchami bir xil (1.0x). FPS'ni oshirmaydi (hatto biroz pasaytiradi), lekin TAA'dan tiniqroq va barqarorroq anti-aliasing beradi. GPU zaxirasi bo'lganda ishlatiladi.

### 3.3. Ray Reconstruction

Ray tracing'da GPU har piksel uchun juda kam nur yuboradi (ko'pincha 1 yoki undan kam). Natija shovqinli bo'ladi. An'anaviy yo'lda har effekt (aks ettirish, global yoritish, soyalar) uchun alohida qo'lda sozlangan denoiser bor, keyin esa kattalashtirish keladi. Har bosqich detalni yo'qotadi.

Ray Reconstruction bu denoiser'larni va kattalashtirishni **bitta AI model** bilan almashtiradi `[NV]`. Model shovqinli nur natijalari bilan birga G-buffer ma'lumotlarini (sirt rangi, normal, g'adir-budirlik kabi) ham oladi. Shuning uchun aks ettirishlar va yorug'lik aniqroq bo'ladi, vaqt bo'yicha "suzish" kamayadi. RTX 20 va undan yangi barcha kartalarda ishlaydi.

### 3.4. Frame Generation

Frame Generation kadrlarni chizmaydi, ularni **interpolyatsiya** qiladi: ikki ketma-ket chizilgan kadr orasiga oraliq kadr yaratadi.

1. GPU A kadrni, keyin B kadrni chizadi.
2. A dan B ga harakat aniqlanadi. Ikki manba ishlatiladi:
   - o'yinning harakat vektorlari (geometriya harakati);
   - **optical flow**: piksellar bo'yicha ko'rinadigan harakat (soyalar, aks ettirishlar, zarrachalar, ya'ni harakat vektorlari bilmaydigan narsalar).
3. AI tarmoq shu ma'lumotlardan A va B oralig'idagi kadrni yaratadi.
4. Ekranga A, AI kadr, B tartibida chiqariladi.

Versiyalar bo'yicha farq:
- **DLSS 3:** optical flow RTX 40 kartalaridagi apparat Optical Flow Accelerator'da hisoblangan. Shuning uchun FG RTX 30 va 20'da yo'q.
- **DLSS 4:** optical flow ham AI model bilan Tensor yadrolarida hisoblanadi. U bir juft kadr uchun bir marta hisoblanib, bir nechta oraliq kadr uchun qayta ishlatiladi. Shu tufayli MFG (bir juftga 3 ta kadr) mumkin bo'ldi.
- **RTX 50 (Blackwell)da flip metering:** kadrlar ekranga chiqish vaqtini displey dvigatelidagi apparat boshqaradi. Shuning uchun AI kadrlar teng oraliqda chiqadi. Busiz MFG notekis (micro-stutter) ko'rinardi `[NV]`.
- **DLSS 4.5 Dynamic MFG:** koeffitsientni (2X dan 6X gacha) monitor chastotasiga yetish uchun o'zi o'zgartiradi. Monitor chastotasidan oshiq kadrlarga hisob sarflanmaydi `[NV]`.

**"8X" va "15/16 piksel" hisobi.** Performance rejimi (har o'qda 50%) piksellarning 1/4 qismini chizadi. Bunga 4X MFG qo'shilsa, ekranda ko'rilgan har 16 pikseldan faqat 1 tasi an'anaviy usulda chizilgan bo'ladi. NVIDIA "8X tezroq" deganda shuni nazarda tutadi. 6X va Performance birga ishlaganda bu nisbat 1/24 ga tushadi.

### 3.5. Kechikish va NVIDIA Reflex

Interpolyatsiya uchun B kadr tayyor bo'lishi kerak. Demak, A kadr ekranga B chizilgunicha kechikib chiqadi, ya'ni kamida bitta chizilgan kadr qadar qo'shimcha kechikish bo'ladi `[3P]`.
- **FPS bilan sezgirlik bir xil emas:** AI kadrlar silliqlikni oshiradi, lekin boshqaruvga javob tezligi chizilgan kadrlar soniga bog'liq qoladi.
- **Reflex:** NVIDIA FG bilan birga Reflex'ni yoqadi. Reflex CPU va GPU orasidagi kadr navbatini qisqartiradi, kadrlar "aynan vaqtida" chiziladi. Bu FG qo'shgan kechikishning bir qismini qoplaydi.
- **Reflex 2 Frame Warp:** kadrni ekranga chiqishidan oldin sichqonchaning eng so'nggi harakati bo'yicha siljitadi. NVIDIA sezilgan kechikishni 75% gacha kamaytirishini aytadi `[NV, vendor da'vosi]`.

Amaliy tavsiya (mustaqil sharhlarda): FG yaxshi ishlashi uchun asosiy (chizilgan) FPS taxminan 60 atrofida bo'lishi kerak. Past asosiy FPS'da artefaktlar va kechikish ko'proq seziladi `[3P]`.

### 3.6. DLSS 5: 3D-Guided Neural Rendering

DLSS 5 boshqa turdagi funksiya: kadrni kattalashtirish yoki ko'paytirish emas, balki **tasvir ko'rinishini o'zgartirish** `[NV]`.
- O'yin dvigateli kadrni chizib bo'lgach, ustidan yakuniy neyron o'tish ishlaydi.
- Kirish: kadr rangi va harakat vektorlari. 4K gacha ishlaydi.
- Maqsad: yorug'lik, materiallar va yuzlarni realistikroq qilish.
- Ishlab chiquvchi boshqaruvlari:
  - Structure Intensity va Tone Intensity: ta'sir kuchi;
  - semantik maskalar va dvigatel maskalari: qaysi joylarga ta'sir qilish.
- Faqat RTX 50 va "RTX Spark" qurilmalarida `[NV]`.
- Yoqilganda qancha FPS ketishini NVIDIA e'lon qilmagan. Mustaqil o'lchovlar topilmadi.

### 3.7. Tensor yadrolari

Tensor yadrolari matritsa ko'paytirishga ixtisoslashgan GPU bloklari; neyron tarmoqlar asosan shu amaldan iborat.
- **4-avlod (RTX 40):** FP8 formatini qo'llaydi.
- **5-avlod (RTX 50):** FP4 formatini ham qo'llaydi.
- **RTX 20/30:** FP8 yo'q. Transformer modellari ularda nisbatan qimmatroq ishlaydi, DLSS 4.5 da bu farq ayniqsa sezilarli `[NV, matbuot orqali]`.

## 4. Sifat rejimlari

Rejim o'qlar bo'yicha kattalashtirish koeffitsientini belgilaydi. Koeffitsientlar NVIDIA DLSS dasturlash qo'llanmasining (rev 310.5.0, 2025 dekabr) uchinchi tomon nusxasidan olingan, NVIDIA saytida tekshirilmagan. Ichki o'lchamlar shu koeffitsientlardan hisoblangan va yaxlitlangan.

| Rejim | Koeffitsient | Har o'qda | 1440p uchun ichki o'lcham | 4K uchun ichki o'lcham |
|---|---|---|---|---|
| DLAA | 1.0x | 100% | 2560x1440 | 3840x2160 |
| Quality | 1.5x | 66.7% | 1707x960 | 2560x1440 |
| Balanced | 1.72x | 58% | 1488x837 | 2233x1256 |
| Performance | 2.0x | 50% | 1280x720 | 1920x1080 |
| Ultra Performance | 3.0x | 33.3% | 853x480 | 1280x720 |

Ko'rinib turibdiki, 4K Performance aslida 1080p'da chiziladi va 4 barobar kam piksel hisoblaydi. Ultra Performance asosan 8K uchun mo'ljallangan.

DLSS 4.5 da NVIDIA rejimga qarab model tanlashni ham o'zgartirdi `[NV]`:
- Performance rejimida M modeli;
- 4K Ultra Performance'da L modeli;
- boshqa rejimlarda K modeli;
- NVIDIA ilovasidagi "Latest" tanlovi o'rniga "Recommended" tanlovi keldi.

## 5. Qaysi kartada nima ishlaydi

NVIDIA DLSS sahifasi bo'yicha `[NV]`:

| Funksiya | RTX 20 | RTX 30 | RTX 40 | RTX 50 |
|---|---|---|---|---|
| Super Resolution, DLAA | ha | ha | ha | ha |
| Ray Reconstruction | ha | ha | ha | ha |
| Transformer modellari | ha (sekinroq) | ha (sekinroq) | ha | ha |
| Frame Generation (2X) | yo'q | yo'q | ha | ha |
| Multi Frame Generation (3X-4X) | yo'q | yo'q | yo'q | ha |
| Dynamic MFG, 6X | yo'q | yo'q | yo'q | ha |
| DLSS 5 Neural Rendering | yo'q | yo'q | yo'q | ha |

GTX kartalarida va NVIDIA bo'lmagan GPU'larda DLSS umuman yo'q.

## 6. O'yinlarga qanday qo'shiladi

- **Integratsiya:** DLSS'ni o'yinning o'zi qo'llab-quvvatlashi kerak, chunki u yuqorida aytilgan kirish ma'lumotlarini (harakat vektorlari, chuqurlik, jitter) beradi. Drayver DLSS'ni ixtiyoriy o'yinga majburan qo'sha olmaydi.
- **NVIDIA Streamline:** NVIDIA'ning ochiq kodli kutubxonasi. O'yin bitta interfeys orqali DLSS SR, RR, FG/MFG va Reflex'ni (hamda boshqa ishlab chiqaruvchilarning upscaler'larini) ulaydi. Oxirgi ko'rsatilgan versiyalar: Streamline 2.14.16, NGX 310.9.16 `[NV]`.
- **Dvigatellar:** Unreal Engine 5.5-5.8 uchun plagin, Unity 2021.2 va undan yangisi `[NV]`.
- **Model presetlari:** ishlab chiquvchi model variantini tanlaydi. J (birinchi transformer, `[3P]`), K, M, L (DLSS 4.5 modellari) `[NV]`. Eski CNN presetlari (masalan D, F) ham bor edi `[3P]`.
- **NVIDIA ilovasidagi DLSS Override:** foydalanuvchi DLSS'ni qo'llaydigan o'yinda modelni, rejimni va FG koeffitsientini o'yin yangilanishini kutmasdan almashtira oladi `[NV]`.
- **DLL fayllari:** DLSS o'yin papkasidagi DLL'lar orqali yetkaziladi (SR uchun odatda `nvngx_dlss.dll`, FG uchun `nvngx_dlssg.dll`, RR uchun `nvngx_dlssd.dll`). Foydalanuvchilar eski o'yinlarda DLL'ni yangisiga almashtirib sifatni oshirishadi. Bu usul bu tadqiqotda alohida tekshirilmagan `[tasdiqlanmagan]`.
- **O'yinlar soni:**
  - DLSS 4: 250 dan ortiq o'yin va ilova (CES 2026) `[NV]`;
  - DLSS 4.5 SR: 400 dan ortiq `[NV]`;
  - bitta uchinchi tomon taqqoslovi: 800 dan ortiq upscaling o'yini, 250 dan ortiq MFG o'yini `[3P]`.

## 7. Cheklovlar va tanqid

- **Artefaktlar:**
  - ghosting (harakatdagi ob'ekt ortida iz qolishi);
  - nozik detallarning (sim, panjara, soch) miltillashi;
  - zarrachalar va shaffof effektlarning xiralashuvi.
  
  Har yangi model ularni kamaytirgan (NVIDIA 4.5 da ghosting kamayganini aytadi), lekin mustaqil raqamli o'lchov topilmadi.
- **"Soxta kadrlar" bahsi:**
  - AI kadrlar FPS hisoblagichini oshiradi, lekin boshqaruvga javobni tezlashtirmaydi.
  - GamersNexus NVIDIA'ning MFG reklamasini (RTX 5090 ni 4090 bilan solishtirish, "16 pikseldan 15 tasi AI") chalg'ituvchi deb atagan `[3P]`.
- **Kechikish:** interpolyatsiya kamida bitta kadr kechikish qo'shadi. Bu sichqoncha bilan o'ynalganda geympad'dagidan ko'proq seziladi `[3P]`.
- **Ortiqcha kadrlar:** monitor chastotasidan oshib ketgan kadrlar ko'rinmaydi, ularga sarflangan hisob behuda ketadi. Dynamic MFG shu muammoga javob `[3P]`.
- **VRAM:** FG va katta modellar qo'shimcha video xotira talab qiladi. NVIDIA har versiyada uni kamaytirganini aytadi (DLSS 4 FG: -30%, DLSS 5: 4K'da -20%).
- **Yopiqlik:** DLSS faqat NVIDIA RTX'da va faqat uni qo'shgan o'yinlarda ishlaydi. Kodi yopiq.

## 8. Raqobatchilar

| Texnologiya | Kimniki | Asosi | Qaysi GPU'da |
|---|---|---|---|
| FSR 1 | AMD | Spatial (bitta kadr), ochiq kod | Istalgan GPU |
| FSR 2 / 3 | AMD | Temporal, qo'lda yozilgan algoritm. FSR 3 da kadr yaratish bor. Ochiq kod | Istalgan GPU |
| FSR 4 va "Redstone" | AMD | ML asosidagi upscaling. Redstone ML kadr yaratish va ray tracing uchun ML funksiyalarini qo'shadi | ML FG faqat RX 9000 (eskilarida zaxira yo'li). ML upscaling SDK 2.4 orqali RX 6000 va undan yangisida `[3P]`. Redstone chiqish sanasi `[tasdiqlanmagan]` |
| XeSS 3 | Intel | ML upscaling, drayver orqali 2X/3X/4X kadr yaratish | Intel Arc'da to'liq, boshqalarida soddaroq yo'l. 200 dan ortiq upscaling, 50 dan ortiq MFG o'yini `[3P]` |
| PSSR | Sony | ML upscaling | Faqat PS5 Pro. PSSR 2 haqida ishonchli ma'lumot topilmadi |
| MetalFX | Apple | Spatial va temporal upscaling. Metal 4 (macOS 26) bilan kadr interpolyatsiyasi va denoising | Apple GPU'lari. Metal 4 uchun M1 va undan yangisi `[3P]`. `MTLFXFrameInterpolator` macOS 26.0 talab qiladi `[Apple]` |

Bir mustaqil sharhga ko'ra, DLSS 4.5 sifat va barqarorlik bo'yicha XeSS 3 dan oldinda `[3P]`. Umuman olganda DLSS bugun ham sifat bo'yicha yetakchi hisoblanadi. FSR 1-3 ning afzalligi: istalgan GPU'da ishlaydi.

## 9. Mac va Wine: DLSS bu yerda ishlaydimi?

**Asl DLSS Apple silicon'da ishlamaydi.** Uning modellari NVIDIA drayveri orqali NVIDIA Tensor yadrolarida ishlaydi, Mac'da esa NVIDIA GPU ham, drayver ham yo'q. (Bu xulosa; uni to'g'ridan-to'g'ri aytgan manba keltirilmagan.)

**Lekin DLSS chaqiruvlarini MetalFX'ga tarjima qilish mumkin.** O'yin DLSS'ni NVIDIA'ning NGX interfeysi orqali chaqiradi. Tarjima qatlami bu chaqiruvlarni qabul qilib, ishni Apple MetalFX'ga bersa, o'yin "DLSS yoqilgan" deb o'ylaydi. Aslida esa kattalashtirish va kadr yaratishni MetalFX bajaradi.
- **CrossOver 26 (2026 fevral):** "Enable DLSS powered by MetalFX" sozlamasi bor. U faqat D3DMetal yoki DXMT bilan va faqat o'yinning o'z menyusida DLSS yoqilganda ishlaydi. CodeWeavers ba'zi o'yinlar bundan tezlashmasligini ochiq yozadi `[CodeWeavers]`. Ushbu repodagi `CROSSOVER.md` da ham shu qayd etilgan.
- **macOS 15 Sequoia:** CodeWeavers blogi bo'yicha, DLSS kadr yaratish va kattalashtirish ortidagi Metal 4 imkoniyatlari bu tizimda ishlamaydi. Bu Metal 4 talab qiladi (macOS 26) `[3P, CodeWeavers xulosasi]`.
- **Apple GPTK sahifasi** DLSS, D3DMetal yoki MetalFX'ni nomma-nom aytmaydi. Unda faqat "upscaling, denoising, and frame generation" va Metal 4 qo'llab-quvvatlashi yozilgan `[Apple]`. GPTK 4.0b3 payload'ida bu `lib/wine/x86_64-windows/nvngx-on-metalfx.dll` (Wine builtin, ichki nomi `nvngx.dll`, Unix yarmi `libd3dshared.dylib`). D3DMetal uni `D3DM_ENABLE_METALFX=1` bilan ishlatadi `[binar, probe bilan tasdiqlangan]`.
- **DXMT** 0.80: `DXMT_ENABLE_NVEXT=1` NVIDIA kengaytmalarini yoqadi, `nvapi64.dll` va `nvngx.dll` ni o'zi beradi (NGX faqat `NVSDK_NGX_D3D11_*`) `[binar, DXMT wiki, probe bilan tasdiqlangan]`.

**Linux bilan taqqoslash.** Linux'da Proton DXVK-NVAPI va `nvngx.dll` orqali haqiqiy DLSS'ni ishga tushiradi. Lekin bu ham NVIDIA GPU talab qiladi va faqat DLSS'ni o'zi qo'shgan o'yinlarda ishlaydi `[NV]`.

### Ko'prik'dagi holat

Ko'prikda ikki xil MetalFX yo'li bor:
- **`metalFXUpscale`** (faqat DXMT, istalgan D3D11 o'yin). `DXMT_CONFIG` va `DXMT_METALFX_SPATIAL_SWAPCHAIN=1` orqali kadrni past o'lchamda chizdirib, MetalFX **spatial** upscaler bilan kattalashtiradi. Bitta kadrga qaraydi, ya'ni FSR 1 sinfi (3.1-bo'lim).
- **`dlss`** ("DLSS via MetalFX", CLI'da `--dlss` / `--no-dlss`). CrossOver 26 dagi "Enable DLSS powered by MetalFX" ning o'xshashi: o'yinning **o'z** DLSS chaqiruvlarini MetalFX'ga beradi. Bottle yoki dastur darajasida yoqiladi, dastur bottle'ning tanlovini o'chira oladi.

**Qanday ishlaydi** (`KoprikKit/Graphics/DLSS.swift`, `Graphics.prepareDLSS`, `GPTKImporter.installDLSS`). Kalit nomlari DXMT 0.80 va D3DMetal 4.0b3 binarlaridan (`strings`) va DXMT wiki'sidan (Vendor Extensions) olingan:

| | D3DMetal (GPTK) | DXMT |
|---|---|---|
| Direct3D | 11 va 12 | faqat 11 |
| Muhit o'zgaruvchisi | `D3DM_ENABLE_METALFX=1` | `DXMT_ENABLE_NVEXT=1` |
| NGX (`nvngx.dll`, `_nvngx.dll`) | Apple'ning `nvngx-on-metalfx.dll` i engine'da shu nomlarga nusxalanadi va `x86_64-unix/{nvngx,_nvngx}.so` → `../../external/libd3dshared.dylib` bog'lanadi | DXMT'ning `nvngx.dll` i system32 ga Wine builtin belgisiz qo'yiladi |
| NVAPI (`nvapi64.dll`) | Apple'niki, `x86_64-unix/nvapi64.so` havolasi bilan | DXMT'niki, belgisiz (Steam boshqa backend'da ishlayotganda o'yin yoniga) |
| DLL tartibi | `nvapi64,nvngx,_nvngx=b,n` | `nvapi64,nvngx,_nvngx=n,b` |
| `NGXCore\FullPath` registri | D3DMetal o'zi yozadi (DLSS'siz ishga tushganda o'chiradi) | Ko'prik har ishga tushirishda `C:\Windows\System32` deb yozadi |
| GPU qanday ko'rinadi (probe) | NVIDIA 0x10de/0x2684, NVAPI "RTX 4090" | NVIDIA 0x10de, NVAPI "NVIDIA GeForce RTX 4090" |

Qoidalar:
- DLSS o'chiq bo'lsa yoki backend DXVK/wined3d bo'lsa: NGX fayllari system32 dan olinadi va `nvapi64=d` qo'yiladi. NVIDIA kartasi yo'q kompyuterdagi kabi, chunki yolg'iz qolgan NVAPI nusxalari xato ishlaydi (B33-B34, `docs/SINOV.md`).
- DXMT'da DLSS yoqilsa, `metalFXUpscale` (spatial) o'chadi. O'yin allaqachon kichik chizadi va temporal scaler to'liq o'lchamga keltiradi, spatial ustidan yana kichraytirib xiralashtirardi.
- Rejim (Quality 1.5x ... Ultra Performance 3x, DLAA) va yoqish-o'chirish o'yinning o'z menyusida. Ko'prik faqat yo'lni ochadi.
- Ilova inspektori va `koprik run` qaror va sababni ko'rsatadi, masalan "DLSS needs D3DMetal or DXMT, and this program runs on DXVK".

**Tekshirilgan** (`scripts/dlss-test/dlssprobe.c`, `docs/SINOV.md` 2026-11-18): yuqoridagi jadvaldagi GPU, NVAPI va NGX D3D11/D3D12 `Init` + `GetCapabilityParameters` natijalari. **Tekshirilmagan:** DLSS qo'llaydigan haqiqiy o'yinda tasvir sifati va FPS, kadr yaratish (DLSSG) va Ray Reconstruction (DLSSD). D3DMetal 4.0b3 binarida `nvngx_dlssg.dll`, `nvngx_dlssd.dll` va `DLSSG.*` parametrlari bor, ya'ni Apple ularni MetalFX kadr interpolyatsiyasi va denoiser'iga ulagan ko'rinadi. Lekin buni o'yinda sinab bo'lmadi.

**Sifat haqida.** MetalFX NVIDIA'ning neyron tarmog'i emas. Temporal scaler xuddi shu kirishlardan (rang, chuqurlik, harakat vektorlari, jitter) foydalanadi, shuning uchun spatial'dan ancha yaxshi. Lekin "DLSS darajasida" degan mustaqil o'lchov topilmadi. DLSS'ni qo'llamaydigan o'yinga (masalan NFS Most Wanted 2012) DLSS qo'shib bo'lmaydi: temporal kattalashtirishga harakat vektorlari kerak, ularni faqat o'yin dvigateli beradi (3.1, 6-bo'lim).

## 10. Noaniq qolgan joylar

- DLSS 5 birinchi o'yinining sanasi: 3 sentyabr yoki 22 sentyabr 2026. "10X" va "2X" tezlashuv raqamlari faqat NVIDIA'dan.
- DLSS 2.0 chiqqan oy: mart yoki aprel 2020.
- Sifat rejimlari koeffitsientlari uchinchi tomon nusxasidan olingan.
- D3DMetal'ning DLSS'ni MetalFX'ga tarjima qilishi Apple tomonidan rasman hujjatlanmagan. Lekin GPTK 4.0b3 da `D3DM_ENABLE_METALFX`, `nvngx-on-metalfx.dll` va NGX'ning D3D11/D3D12 ishga tushishi probe bilan tasdiqlandi (9-bo'lim). GPTK 3.0 sanasi (2025-12-05) faqat ikkilamchi manbada.
- `D3DM_NVNGX_PATH` va WINEPREFIX dagi `gpuinfo` fayli D3DMetal binarida bor, vazifasi aniqlanmadi. Ko'prik ularni ishlatmaydi.
- NGX yuklovchisi `_nvngx.dll` va `nvngx.dll` ni qaysi tartibda sinashi hujjatlanmagan. Ko'prik ikkalasini ham qo'yadi (DXVK-NVAPI va Proton kabi).
- FSR Redstone chiqish sanasi, PSSR 2 holati va MetalFX kadr interpolyatsiyasi e'lon qilingan yil tekshirilmagan.
- DLSS DLL nomlari va almashtirish usuli bu tadqiqotda alohida tekshirilmagan.

## Manbalar

NVIDIA:
- https://www.nvidia.com/en-sg/geforce/technologies/dlss/
- https://www.nvidia.com/en-us/geforce/news/dlss4-multi-frame-generation-ai-innovations
- https://www.nvidia.com/en-us/geforce/news/dlss-4-5-dynamic-multi-frame-gen-6x-2nd-gen-transformer-super-res/
- https://www.nvidia.com/en-sg/geforce/news/dlss5-breakthrough-in-visual-fidelity-for-games
- https://developer.nvidia.com/blog/whats-new-for-game-developers-dlss-5-with-3d-guided-neural-rendering-nvidia-ace-updates-and-new-rtx-kit-capabilities/
- https://developer.nvidia.com/rtx/dlss
- https://docs.nvidia.com/datacenter/tesla/driver-installation-guide/gaming.html

Apple va CodeWeavers:
- https://developer.apple.com/games/game-porting-toolkit
- https://developer.apple.com/documentation/metalfx/mtlfxframeinterpolatordescriptor
- https://codeweavers.helpjuice.com/en_US/advanced-settings-in-crossover-mac-26
- https://www.codeweavers.com/blog/mjohnson/2026/02/10/crossover-26-cures-artificial-incompatibility-with-windows-games-on-mac
- https://github.com/Gcenx/game-porting-toolkit/releases

DXMT va boshqa tarjima qatlamlari:
- https://github.com/3Shain/dxmt/wiki/Vendor-Extensions
- https://github.com/3Shain/dxmt/releases
- https://github.com/jp7677/dxvk-nvapi (NGX uchun `nvngx.dll` va `_nvngx.dll` system32 da)

Uchinchi tomon:
- https://techpowerup.com/review/nvidia-geforce-rtx-50-technical-deep-dive/4.html
- https://gamersnexus.net/gpus/fake-frames-tested-dlss-40-mfg-4x-nvidias-misleading-review-guide
- https://www.tomshardware.com/pc-components/gpus/nvidia-dlss-4-5-dynamic-mfg-plus-5x-and-6x-framegen-modes-enter-beta-for-rtx-50-series-users-update-offers-greater-control-over-generated-frame-rates-and-more-headroom-for-high-refresh-rate-displays
- https://www.notebookcheck.net/Nvidia-DLSS-4-5-brings-2nd-gen-Transformer-and-6x-multi-frame-gen-to-RTX-50-Blackwell-RTX-20-and-RTX-30-stand-to-benefit-with-caveats.1197464.0.html
- https://wccftech.com/nvidia-dlss-5-neural-rendering-now-available-in-portal-with-rtx-and-half-life-2-rtx-demo-alongside-6x-multi-frame-generation/
- https://developer.unigine.com/docs/latest/editor2/settings/render_settings/upscalers/
- https://hothardware.com/news/amd-fsr-redstone-releases-today-four-fancy-graphics-features-for-radeon-gpus
- https://www.guru3d.com/story/amd-confines-fsr-redstone-to-radeon-rx-9000-series-gpus/
- https://www.noobfeed.com/hardware/intel-xess-3-multi-frame-generation-performance-latency
- https://www.engadget.com/gaming/metal-4-for-macos-tahoe-26-introduces-new-gaming-features-like-frame-interpolation-183247623.html
- https://www.techspot.com/news/108556-apple-macos-tahoe-brings-major-gaming-improvements-through.html
