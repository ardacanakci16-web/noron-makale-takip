# Nöron Makale Takip Arayüzü — Kurulum

## 1. Veritabanını kur (bir kez)
1. Supabase panelinde **SQL Editor → New query** aç.
2. `supabase/schema.sql` dosyasının tamamını yapıştır ve **Run**'a bas.
   Tablolar, güvenlik kuralları (RLS), dosya deposu (`articles` bucket) ve iş akışı fonksiyonları oluşur.

## 2. Supabase Auth ayarları
- **Authentication → Sign In / Providers → Email:** **Confirm email** kapalı olsun
  (kayıt olan kişi e-posta doğrulaması beklemeden hemen giriş yapar).
- **Authentication → URL Configuration → Site URL:** `http://localhost:3000`
  (Vercel'e yayınlayınca oradaki adresi yaz.)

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
editörlere bildirim → Birincil Editör "Submitlenmiştir" / "Kabul Edilmiştir" → dergiden revize/red
durumunda editörler dosya + süre iletir; red sonrası yeni dergi için düzenleme veya arşiv.

## Notlar
- Süre kontrolleri (hakem süresi, 24 saat), biri uygulamayı açtığında otomatik yapılır.
- Bir kişi birden fazla role sahip olabilir. Ancak kendi makalesinde editör onayı veremez, hakem olamaz.
- `schema.sql` yeniden çalıştırılırsa Admin e-postası şablon değerine döner; ardından `roles.local.sql` dosyasını da tekrar çalıştır.
