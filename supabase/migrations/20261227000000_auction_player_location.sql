-- add village and district (only) to the public auction snapshot
do $m$
declare d text := pg_get_functiondef('public.auction_snapshot()'::regprocedure);
begin
  if position('''village''' in d) = 0 then
    d := replace(d, '''again'', p.attempts > 0', '''again'', p.attempts > 0, ''village'', nullif(btrim(r.village), ''''), ''district'', nullif(btrim(r.district), '''')');
    execute d;
  end if;
end $m$;
