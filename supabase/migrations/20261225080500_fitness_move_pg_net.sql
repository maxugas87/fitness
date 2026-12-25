
-- pg_net belongs in the extensions schema (security advisor 0014)
drop extension if exists pg_net;
create extension pg_net with schema extensions;
