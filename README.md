# Nöron Makale Takip Arayüzü

**Yapay Zeka Araştırma Merkezi makalelerinin yazımdan iç denetime, iç hakemlikten dergi gönderimi ve kabulüne kadar tüm sürecini tek yerden yöneten, Supabase tabanlı web uygulaması.**

Merkezdeki makaleler; iki aşamalı editör onayı, üç iç hakem değerlendirmesi ve tek bir corresponding author üzerinden yürüyen dergi gönderimiyle çok adımlı bir süreçten geçiyor. Bu süreç e-posta ve mesajlarla takip edildiğinde onaylar, süreler ve revizyon dosyaları kolayca kayboluyor. Nöron her makalenin hangi aşamada, kimin işleminde ve ne kadar süresi kaldığını gösterir. Kuralları ise doğrudan veritabanında uygular: yetkisi olmayan hiç kimse bir aşamayı atlayamaz.

<p align="center">
  <img src="assets/demo.gif" alt="Nöron demo" width="900">
  <br><em>Giriş ekranı, makale yaşam döngüsü, rol–yetki matrisi ve sistem mimarisi.</em>
</p>

**Canlı:** https://noron-makale-takip.vercel.app

## Özet

| | |
|---|---|
| **Problem** | Makale yazım → iç denetim → iç hakemlik → dergi gönderimi → revizyon/kabul sürecinin dağınık takibi; kaçırılan süreler ve belirsiz sorumluluklar |
| **Yöntem** | Durum makinesi olarak modellenmiş iş akışı; her geçiş rol ve aşama kontrolü yapan PostgreSQL fonksiyonlarıyla; Row Level Security ile satır düzeyinde erişim |
| **Altyapı** | Next.js 16 · React 19 · Tailwind CSS 4 · Supabase (Auth, PostgreSQL, Storage) · Vercel |
| **Rapor** | [`KURULUM.md`](KURULUM.md) · [`supabase/schema.sql`](supabase/schema.sql) |

## Mimari

<p align="center">
  <img src="assets/architecture.png" alt="Mimari" width="900">
  <br><em>Arayüz yalnızca herkese açık publishable key ile bağlanır. Tüm yetki ve iş akışı kuralları Supabase içinde, RLS politikaları ve SECURITY DEFINER fonksiyonlarıyla zorlanır. Tablolara doğrudan yazma kapalıdır.</em>
</p>

## İş akışı ve kurallar

### 1. Makale yaşam döngüsü
![Yaşam döngüsü](docs/workflow.png)

Yazar makaleyi hedef dergi bilgileriyle (ad, yayıncı, Q değeri, indeksler, link) yükler ve her gönderimde 13 maddelik gönderim öncesi kontrol listesini işaretler. Yüklenen makale önce Birincil, sonra İkincil Editör onayından geçer. İki aşamada da revizyon istenirse makale notlarla yazara döner ve düzeltmeden sonra süreç Birincil Editörden yeniden başlar. Onaylanan makaleye editör 3 iç hakem ve bir değerlendirme süresi atar. Hakem onayından sonra yazara **24 saatlik submit izni** açılır. Yazar 5 maddelik kontrol listesini onaylayarak gönderim bildirimini yapar ve tüm editörlere bildirim gider. Global **Submitlenmiştir** ve **Kabul Edilmiştir** durumlarını yalnızca Birincil Editör değiştirebilir. Dergiden revizyon gelirse yalnızca Birincil Editör dergi şablonu, hakem dosyaları ve notlarla makaleyi yazara düzenlemeye açar (sonradan Makale Listesi'ne eklenen makaleler de buradan revizyona açılabilir). Yazar güncel PDF'i yükleyip gönderdiğinde makale yeniden **Birincil Editör → İkincil Editör → 3 iç hakem → 24 saatlik submit izni → Submitlenmiştir** onay sürecinden geçer. Red gelirse makale yeni bir dergi için düzenlenir ya da arşivlenir. Submitlenen makaleler **Makale Listesi**'ne otomatik eklenir ve dergi süreci ilerledikçe durumları güncellenir. Merkezdeki kişilerin ORCID, e-posta ve kurum bilgileri **Yazar Bilgileri** sayfasında tutulur; iki listeyi de yalnızca editörler değiştirebilir.

### 2. Hakem karar kuralı
![Hakem kuralı](docs/review-rule.png)

Üç hakemin tamamı onaylarsa submit izni hemen açılır. Süre dolduğunda **2 onay**, üçüncü hakem dönüş yapmamışsa ve revizyon talebi yoksa yeterli sayılır. Herhangi bir revizyon talebi makaleyi tüm notlarla yazara döndürür ve düzeltmeden sonra aynı hakemlerle yeni bir tur başlar. Yeterli onay yoksa editörler bilgilendirilir ve süreyi uzatabilir. Süre kontrolleri, uygulama açıldıkça çalışan `check_deadlines()` fonksiyonuyla yapılır. Site içi her bildirim ayrıca e-posta olarak gönderilir (`pg_net` → `/api/notify` → Gmail SMTP).

### 3. Rol–yetki matrisi
![Roller](docs/roles.png)

Yalnızca **edu.tr** uzantılı e-postalarla kayıt olunur ve kayıt e-posta ile doğrulanır. Kayıt olan herkes **Araştırmacı** rolüyle başlar. Editör ve hakem rolleri kurulumda e-posta listesiyle tanımlanır (`supabase/roles.local.sql`) ve kişi kayıt olduğunda otomatik verilir. Admin paneli sonradan değişiklik için yedek olarak durur. Bir kişi birden fazla role sahip olabilir ama kendi makalesinde hakem olamaz. Hakemler birbirinin kararını görmez.

## Kurulum ve çalıştırma

```bash
git clone https://github.com/ardacanakci16-web/noron-makale-takip.git
cd noron-makale-takip
npm install
cp .env.example .env.local        # Supabase URL ve publishable key'i yazın
```

Supabase panelinde **SQL Editor**'de sırayla çalıştırın:

```text
supabase/schema.sql               # tablolar, RLS, storage, iş akışı fonksiyonları
supabase/roles.local.sql          # roles.example.sql'in gerçek e-postalarla kopyası
supabase/data.local.sql           # data.example.sql biçiminde yazar bilgileri ve eski makale listesi
```

```bash
npm run check                     # Node, bağımlılıklar ve Supabase şemasını doğrular
npm run dev                       # http://localhost:3000
npm run build                     # üretim derlemesi
```

Supabase'de **Authentication → URL Configuration → Site URL** alanına sitenin adresini yazın. Ayrıntılar: [`KURULUM.md`](KURULUM.md).

## Proje yapısı

```text
noron-makale-takip/
├── assets/
│   ├── architecture.png        # mimari diyagram
│   ├── demo.gif                # README demosu
│   └── login.png
├── docs/
│   ├── workflow.png            # makale yaşam döngüsü
│   ├── review-rule.png         # hakem karar kuralı
│   └── roles.png               # rol–yetki matrisi
├── scripts/
│   └── check_install.mjs       # npm run check
├── src/
│   ├── app/
│   │   ├── page.tsx            # rol bazlı ana ekran
│   │   ├── login/page.tsx      # kayıt / giriş
│   │   ├── articles/new/       # yeni makale formu
│   │   ├── articles/[id]/      # makale detayı
│   │   ├── admin/page.tsx      # rol yönetimi
│   │   ├── makale-listesi/     # dergiye giden makaleler
│   │   ├── yazarlar/           # Yazar Bilgileri (ORCID, e-posta, kurum)
│   │   ├── dosya/              # dosyayı yeni sekmede açar
│   │   ├── api/notify/route.ts # bildirim e-postası (Gmail SMTP)
│   │   └── profile/page.tsx    # ad, e-posta ve şifre değişikliği
│   ├── components/
│   │   ├── ActionPanel.tsx     # rol ve duruma göre işlemler
│   │   ├── AuthorsEditor.tsx   # yazar ekle/çıkar/sırala
│   │   ├── JournalFields.tsx   # hedef dergi bilgileri
│   │   ├── RecordManager.tsx   # editörlerin düzenlediği tablolar
│   │   ├── ThemeToggle.tsx     # açık / karanlık mod
│   │   ├── UploadChecklist.tsx # gönderim öncesi kontrol listesi
│   │   ├── AppShell.tsx        # üst menü, bildirimler, oturum koruması
│   │   ├── AuthProvider.tsx
│   │   └── ui.tsx
│   └── lib/                    # Supabase istemcisi, tipler, sabitler
├── supabase/
│   ├── schema.sql              # tam şema
│   ├── 002_yazar_ve_eposta.sql # mevcut kurulumlar için güncelleme
│   ├── 003_revizyonlar.sql     # edu.tr, düzenleme, silme, e-posta bildirimleri
│   ├── 004_liste_ve_kontrol.sql # kontrol listesi, Yazar Bilgileri, Makale Listesi, dergi bilgileri
│   ├── 005_dergi_revizyonu.sql  # dergi revizyonu (1. Editör → Yazar → 1. Editör onayı → 24s submit izni)
│   ├── 006_liste_revizyon.sql   # Makale Listesi'ndeki kayıtları sorumlu yazara revizyona açma
│   ├── 007_dergi_revizyon_tam_surec.sql # dergi revizyonu sonrası 1. Editör → 2. Editör → 3 hakem süreci
│   ├── 008_guvenlik_ve_iso9001.sql      # OWASP güvenlik sertleştirmesi ve ISO 9001 denetim izi / sürümleme
│   ├── 009_yazar_dosya_yonetimi.sql     # yazar dosya geri çekme ve değiştirme
│   ├── 010_editor_kendi_makalesi.sql    # 1. ve 2. editörün kendi makalesinde onay verebilmesi
│   ├── 011_makale_listesi_onay_etiketi.sql # tüm makalelerin Makale Listesi'nde onay etiketleriyle görünmesi
│   ├── 012_sade_silme.sql               # makale silmede zorunlu gerekçe şartının kaldırılması
│   ├── 013_onay_geri_cek.sql            # 1. ve 2. editörün onayını geri çekebilmesi
│   ├── 014_genis_onay_geri_cek.sql      # hakem ve submit aşamalarından da onay/süreç geri çekme
│   ├── roles.example.sql       # başlangıç rolleri şablonu
│   └── data.example.sql        # yazar bilgileri / makale listesi şablonu
├── KURULUM.md
├── LICENSE
└── README.md
```

## Atıf

```bibtex
@software{canakci2026noron,
  author = {Çanakçı, Arda},
  title  = {Nöron Makale Takip Arayüzü},
  year   = {2026},
  url    = {https://github.com/ardacanakci16-web/noron-makale-takip}
}
```

## Lisans

[MIT](LICENSE)

## Yazar

**Arda Çanakçı** · GitHub: [@ardacanakci16-web](https://github.com/ardacanakci16-web)
