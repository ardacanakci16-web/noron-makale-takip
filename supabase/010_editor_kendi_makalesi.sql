-- =====================================================================
-- 010: 1. Editör ve 2. Editör kendi makalelerinde de editör onayı verebilir.
--      (Kendi makalesine hakem olarak atanamama kuralı aynen korunur.)
-- Supabase SQL Editor'de çalıştırın (birden fazla kez çalıştırmak güvenlidir).
-- =====================================================================

create or replace function public.editor_decide(p_article uuid, p_approve boolean, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare a public.articles; stage text;
begin
  a := private.get_article(p_article);

  if a.status = 'editor1_review' then
    if not public.has_role('primary_editor') then raise exception 'Bu aşama Birincil Editör yetkisi gerektirir.'; end if;
    stage := 'Birincil Editör';
  elsif a.status = 'editor2_review' then
    if not public.has_role('secondary_editor') then raise exception 'Bu aşama İkincil Editör yetkisi gerektirir.'; end if;
    stage := 'İkincil Editör';
  else
    raise exception 'Makale editör onayı aşamasında değil.';
  end if;

  if not p_approve then
    if coalesce(trim(p_note), '') = '' then raise exception 'Revizyon notu zorunludur.'; end if;
    update public.articles set status = 'editor_revision', updated_at = now() where id = p_article;
    perform private.log(p_article, stage || ' revizyon istedi', p_note);
    perform private.notify(private.author_ids(p_article), p_article,
      private.title_of(p_article) || ' için ' || stage || ' revizyon istedi.');
  elsif a.status = 'editor1_review' then
    update public.articles set status = 'editor2_review', updated_at = now() where id = p_article;
    perform private.log(p_article, 'Birincil Editör onayladı', p_note);
    perform private.notify(private.role_ids(array['secondary_editor']::public.app_role[]), p_article,
      private.title_of(p_article) || ' İkincil Editör onayınızı bekliyor.');
  else
    update public.articles set status = 'reviewer_assignment', updated_at = now() where id = p_article;
    perform private.log(p_article, 'İkincil Editör onayladı', p_note);
    perform private.notify(private.role_ids(array['primary_editor','secondary_editor']::public.app_role[]),
      p_article, private.title_of(p_article) || ' iki editörden de onay aldı, hakem ataması bekleniyor.');
  end if;
end $$;

revoke execute on function public.editor_decide(uuid, boolean, text) from public, anon;
grant execute on function public.editor_decide(uuid, boolean, text) to authenticated;
