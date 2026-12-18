-- Örnek: Yazar Bilgileri ve eski Makale Listesi kayıtları.
-- Gerçek verilerinizi supabase/data.local.sql dosyasına yazın (git'e gönderilmez).

insert into public.researchers (full_name, orcid, email, institution)
values ('Örnek Araştırmacı', '0000-0000-0000-0000', 'arastirmaci@ornek.edu.tr', 'Department of Computer Engineering, Example University, Türkiye');

insert into public.publications (title, sent_date, journal, author_name, status, note, quartile, indexes)
values ('Example Article Title', '2026-01-01', 'Example Journal', 'Örnek Araştırmacı', 'Değerlendirmede', 'Dergi makaleyi incelemeye aldı.', 'Q2', 'SCIE, Scopus');
