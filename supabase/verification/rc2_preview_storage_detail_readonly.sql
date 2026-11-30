-- RC2 Preview STORAGE DETAIL (read-only). One SELECT statement. Changes nothing.
-- Run only on the project the release owner has named as PREVIEW and the Preview owner has confirmed, after verifying this
-- file's SHA-256 against docs/release/rc2-preview-precheck-instructions.md. Not yet executed anywhere.
-- Returns, in this order: (1) a state row saying whether the M8 policy changes are present, (2) every policy on storage.objects
-- with its complete USING and WITH CHECK expression text, (3) the configuration of the three RC2 buckets including allowed MIME types.
-- The output holds policy text, bucket settings and names only. It contains no keys, no row data and no personal data.
select kind, name, attributes, using_expression, check_expression
from (
  select 1 as grp, 'state' as kind, 'M8 applied?' as name,
         case
           when exists (select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'media_public_write'
                          and coalesce(with_check, '') like '%is_admin%' and coalesce(with_check, '') not like '%is_contributor_or_above%'
                          and coalesce(with_check, '') not like '%is_editor_or_admin%')
            and exists (select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'media_private_write'
                          and coalesce(with_check, '') like '%uploads/%')
           then 'M8 policy markers PRESENT (public write admin-only and private write has a path test)'
           when exists (select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname in ('media_public_write', 'media_private_write'))
           then 'M8 policy markers ABSENT (media write policies exist in their pre-M8 form)'
           else 'media write policies not found'
         end as attributes,
         '' as using_expression, '' as check_expression
  union all
  select 2, 'policy', policyname, cmd || ' / ' || permissive || ' / roles ' || roles::text, coalesce(qual, ''), coalesce(with_check, '')
    from pg_policies where schemaname = 'storage' and tablename = 'objects'
  union all
  select 3, 'bucket', id,
         'public=' || public::text || ' / size_limit=' || coalesce(file_size_limit::text, 'none'),
         coalesce(array_to_string(allowed_mime_types, ', '), 'no MIME restriction'), ''
    from storage.buckets where id in ('media-public', 'media-private', 'edition-pdfs')
) t
order by grp, name;
