-- Rollback for 20261126010000_publications_pdf_path_unique.sql. Drops only the index; no data is touched.
-- Effect: the same PDF object can again be attached to more than one edition (see edition-pdf-storage-security.md).
drop index if exists public.publications_pdf_path_unique;
