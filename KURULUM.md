# Nöron Makale Takip Arayüzü — Kurulum

## 0. Mevcut kurulumu güncelleme
Veritabanı daha önce kurulduysa yalnızca sırasıyla güncellemeleri çalıştır:
`supabase/002_yazar_ve_eposta.sql`, `supabase/003_revizyonlar.sql`, `supabase/004_liste_ve_kontrol.sql`, `supabase/005_dergi_revizyonu.sql`, `supabase/006_liste_revizyon.sql`, `supabase/007_dergi_revizyon_tam_surec.sql`, `supabase/008_guvenlik_ve_iso9001.sql`, `supabase/009_yazar_dosya_yonetimi.sql`, `supabase/010_editor_kendi_makalesi.sql`, `supabase/011_makale_listesi_onay_etiketi.sql`, `supabase/012_sade_silme.sql`, `supabase/013_onay_geri_cek.sql`, `supabase/014_genis_onay_geri_cek.sql`.
Ardından Yazar Bilgileri ve eski Makale Listesi kayıtları için `supabase/data.local.sql` dosyasını çalıştır
(örnek biçim: `supabase/data.example.sql`). Bu dosyalar tekrar çalıştırıldığında çift kayıt oluşturmaz.

## 1. Veritabanını kur (bir kez)
1. Supabase panelinde **SQL Editor → New query** aç.
2. `supabase/schema.sql` dosyasının tamamını yapıştır ve **Run**'a bas.
   Tablolar, güvenlik kuralları (RLS), dosya deposu (`articles` bucket) ve iş akışı fonksiyonları oluşur.

## 2. E-posta (Gmail SMTP) ve Supabase Auth ayarları
Kayıt doğrulaması, şifre sıfırlama ve bildirim e-postaları `noron.makale.takip@gmail.com` üzerinden gider.

1. Gmail hesabında **2 Adımlı Doğrulama**yı aç, ardından https://myaccount.google.com/apppasswords
   adresinden bir **uygulama şifresi** oluştur (16 haneli).
2. Supabase → **Authentication → Emails → SMTP Settings**: Enable custom SMTP
   - Sender email: `noron.makale.takip@gmail.com` · Sender name: `Nöron Makale Takip`
   - Host: `smtp.gmail.com` · Port: `465` · Username: `noron.makale.takip@gmail.com` · Password: uygulama şifresi
3. Supabase → **Authentication → Sign In / Providers → User Signups → Confirm email**: **açık**.
4. Supabase → **Authentication → URL Configuration**:
   - Site URL: `https://noron-makale-takip.vercel.app`
   - Redirect URLs: `https://noron-makale-takip.vercel.app/**`
5. Vercel → proje → **Settings → Environment Variables** → `SMTP_PASS` = uygulama şifresi (Production),
   ardından yeniden yayınla. (`SMTP_USER` ve `SITE_URL` tanımlı.)

## 3. Uygulamayı çalıştır
```powershell
cd noron
npm install
npm run dev
```
Tarayıcıda http://localhost:3000 adresini aç.

## 4. Roller
`supabase/roles.example.sql` dosyasını `supabase/roles.local.sql` adıyla kopyala, Admin e-postasını ve
editör/hakem e-postalarını yaz, SQL Editor'de çalıştır. (`roles.local.sql` GitHub'a yüklenmez.)
Kişiler bu e-postalarla kayıt olduğunda rolleri otomatik gelir. Sonradan değişiklik için Admin Paneli kullanılabilir.

## İş akışı özeti
Yazar PDF yükler → Birincil Editör → İkincil Editör (ikisinde de revizyon yazara döner, düzeltme sonrası
Birincil Editörden yeniden başlar) → editör 3 hakem atar ve süre belirler → 3 onay **veya** süre dolunca
2 onay (revizyon talebi yoksa) → yazara 24 saatlik submit izni → 5 maddelik kontrol listesi → tüm
editörlere bildirim → Birincil Editör "Submitlenmiştir" / "Kabul Edilmiştir" → dergiden revizyon gelirse
yalnızca Birincil Editör dergi şablonu + dosyalar ile makaleyi yazara düzenlemeye açar → yazar güncel PDF
yükleyip gönderdiğinde süreç yeniden Birincil Editör → İkincil Editör → 3 iç hakem → 24 saatlik submit
izni → Submitlenmiştir olarak işler; red sonrası yeni dergi için düzenleme veya arşiv.

## Notlar
- Süre kontrolleri (hakem süresi, 24 saat), biri uygulamayı açtığında otomatik yapılır.
- Bir kişi birden fazla role sahip olabilir. Ancak kendi makalesinde hakem olamaz.
- `schema.sql` yeniden çalıştırılırsa Admin e-postası şablon değerine döner; ardından `roles.local.sql` dosyasını da tekrar çalıştır.
