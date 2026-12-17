-- =====================================================================
-- BAŞLANGIÇ ROLLERİ — ÖRNEK
-- Bu dosyayı roles.local.sql adıyla kopyala ve gerçek e-postaları yaz.
-- schema.sql'den SONRA SQL Editor'de çalıştır. Birden fazla kez çalıştırılabilir.
-- Listelenen kişiler bu e-postalarla kayıt olduğunda rolleri otomatik verilir;
-- zaten kayıtlılarsa hemen verilir. Herkes ayrıca Araştırmacı rolü alır.
-- =====================================================================

-- Bu e-postayla kayıt olan kişi Admin olur
create or replace function private.admin_email() returns text
language sql stable as $$ select 'admin@example.com'::text $$;

insert into public.role_invites (email, role) values
  ('birincil.editor@example.com',       'primary_editor'),
  ('ikincil.editor@example.com',        'secondary_editor'),
  ('hakem1@example.com',                'reviewer'),
  ('hakem2@example.com',                'reviewer'),
  ('hakem3@example.com',                'reviewer')
on conflict do nothing;

-- Zaten kayıtlı olanlara hemen uygula
insert into public.user_roles (user_id, role)
select p.id, i.role from public.role_invites i join public.profiles p on p.email = i.email
on conflict do nothing;
delete from public.role_invites i using public.profiles p where p.email = i.email;

insert into public.user_roles (user_id, role)
select id, 'admin' from public.profiles where email = private.admin_email()
on conflict do nothing;
