-- =====================================================================
-- GÜNCELLEME 002 — schema.sql'i daha önce çalıştırdıysan bunu da çalıştır.
-- 1) Yazar sayısı sınırı kalkar (en az 1 yazar, üst sınır yok)
-- 2) Kullanıcı e-postasını değiştirdiğinde profil güncellenir ve yeni
--    e-postaya tanımlı roller (ör. yanlış e-postayla kayıt olduysa) verilir
-- Birden fazla kez çalıştırılabilir.
-- =====================================================================

alter table public.article_authors drop constraint if exists article_authors_position_check;
alter table public.article_authors add constraint article_authors_position_check check (position >= 1);

create or replace function private.handle_user_email_change() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  update public.profiles set email = lower(new.email) where id = new.id;

  insert into public.user_roles (user_id, role)
  select new.id, role from public.role_invites where email = lower(new.email)
  on conflict do nothing;
  delete from public.role_invites where email = lower(new.email);

  if lower(new.email) = private.admin_email() then
    insert into public.user_roles (user_id, role) values (new.id, 'admin') on conflict do nothing;
  end if;
  return new;
end $$;

drop trigger if exists on_auth_user_email_changed on auth.users;
create trigger on_auth_user_email_changed
  after update of email on auth.users
  for each row when (old.email is distinct from new.email)
  execute function private.handle_user_email_change();

revoke execute on function private.handle_user_email_change() from public, anon, authenticated;
grant execute on function private.handle_user_email_change() to supabase_auth_admin;
