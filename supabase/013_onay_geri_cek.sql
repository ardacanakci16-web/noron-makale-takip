-- =====================================================================
-- 013: Editör onayını geri çekme (editor_withdraw_approval)
--   - 1. Editör: makale henüz editor2_review iken editor1_review'a geri alabilir.
--   - 2. Editör: makale henüz reviewer_assignment iken editor2_review'a geri alabilir.
-- Supabase SQL Editor'de çalıştırın (birden fazla kez çalıştırmak güvenlidir).
-- =====================================================================

create or replace function public.editor_withdraw_approval(
  p_article uuid,
  p_note text default null
) returns void language plpgsql security definer set search_path = public as $$
declare a public.articles;
begin
  a := private.get_article(p_article);

  if a.status = 'editor2_review' then
    if not public.has_role('primary_editor') then
      raise exception 'Bu onayı yalnızca Birincil Editör geri çekebilir.';
    end if;
    update public.articles set status = 'editor1_review', updated_at = now() where id = p_article;
    perform private.log(p_article, 'Birincil Editör onayını geri çekti', p_note);
    perform private.notify(
      private.role_ids(array['secondary_editor']::public.app_role[]),
      p_article,
      private.title_of(p_article) || ' için Birincil Editör onayını geri çekti.'
    );
  elsif a.status = 'reviewer_assignment' then
    if not public.has_role('secondary_editor') then
      raise exception 'Bu onayı yalnızca İkincil Editör geri çekebilir.';
    end if;
    update public.articles set status = 'editor2_review', updated_at = now() where id = p_article;
    perform private.log(p_article, 'İkincil Editör onayını geri çekti', p_note);
    perform private.notify(
      private.role_ids(array['primary_editor']::public.app_role[]),
      p_article,
      private.title_of(p_article) || ' için İkincil Editör onayını geri çekti.'
    );
  else
    raise exception 'Onay yalnızca bir sonraki aşama henüz tamamlanmadan geri çekilebilir.';
  end if;
end $$;

revoke execute on function public.editor_withdraw_approval(uuid, text) from public, anon;
grant execute on function public.editor_withdraw_approval(uuid, text) to authenticated;
