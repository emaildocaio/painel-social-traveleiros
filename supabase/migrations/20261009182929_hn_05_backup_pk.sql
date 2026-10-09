-- Hey Ninja · Fase 1 · 05 — chave primária nas tabelas de backup (advisor "no_primary_key").
do $$
declare t text;
begin
  for t in select tablename from pg_tables where schemaname = 'backup_20261009' loop
    execute format('alter table backup_20261009.%I add column backup_linha bigint generated always as identity primary key', t);
  end loop;
end;
$$;
