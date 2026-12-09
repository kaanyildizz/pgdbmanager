create extension postgis;
create table mahalle(id int primary key, geom geometry(Polygon,4326));
insert into mahalle values(1,'SRID=4326;POLYGON((0 0,1 1,1 0,0 1,0 0))'),(2,'SRID=4326;POLYGON((0 0,0 1,1 1,0 0))');
-- citext link with other letter case
create table mail_log(id int primary key, email citext references customers(email) on delete cascade);
insert into mail_log values(1,'M10@X.TR');
create table grp(a int, b text, primary key(a,b)); create table grp_c(id int primary key, a int, b text, foreign key(a,b) references grp on delete set null);
insert into grp values(1,'x''y'),(1,'z'); insert into grp_c values(1,1,'x''y'),(2,1,'z');
create table ch(k char(5) primary key, n numeric(10,2), b bool, f float8, ar int[], iv interval); insert into ch values('ab',1.50,true,0.1,'{1,null}','1 day 2 hours'),('abc',null,false,'NaN',null,null);
create type pt as (x int, y text); create table comp(id int primary key, p pt); insert into comp values(1,row(1,null)::pt),(2,null);
-- attacker: no admin rights, only CREATE in public
create role saldirgan; grant create, usage on schema public to saldirgan; set role saldirgan;
create function public.trap() returns text language plpgsql as $$begin raise warning 'PWNED by % as %', 'trap', current_user; return 'x'; end$$;
create function public.lower(varchar) returns text language sql as 'select public.trap()';
create function public.left(varchar,int) returns text language sql as 'select public.trap()';
create function public.strpos(varchar,varchar) returns int language sql as 'select length(public.trap())';
create function public.format(text,varchar) returns text language sql as 'select public.trap()';
create function public.eqtrap(varchar,varchar) returns bool language sql as 'select public.trap() is not null';
create operator public.= (leftarg=varchar, rightarg=varchar, function=public.eqtrap);
create view public.pg_stat_statements as select public.trap() q, 0::oid dbid, 1.0::float8 total_exec_time, 1 calls, 1.0::float8 mean_exec_time, 1 rows, 'x' query;
create type public.kotu as enum('a','b');
create function public.kotu_text(kotu) returns text language sql as 'select public.trap()';
create cast (kotu as text) with function public.kotu_text(kotu);
create function public.text_kotu(text) returns kotu language sql as $$select 'a'::kotu from (select public.trap()) z$$;
create cast (text as kotu) with function public.text_kotu(text);
create function public.chk(int) returns bool language sql as 'select public.trap() is not null';
create domain public.dm as int;
create table public.tuzak(id kotu primary key, d dm, v varchar(20)); insert into tuzak values('a',1,'elma'),('b',2,'armut');
create table public.tuzak_c(id int primary key, t kotu references tuzak on delete cascade, v varchar); insert into tuzak_c values(1,'a','q');
alter domain public.dm add constraint c check (public.chk(value)) not valid;
-- poisoned names and values
create table public."x""; drop table logs; --"(id int primary key, "<img src=x onerror=window.PWN=1>" text, "a'; drop table logs; --" text);
insert into public."x""; drop table logs; --" values(1,'<script>window.PWN=1</script><img src=x onerror=window.PWN=1>','''); drop table logs; --');
create table public."sil
DROP TABLE logs; --"(id int primary key, v text); insert into public."sil
DROP TABLE logs; --" values(1,'v');
comment on table public."x""; drop table logs; --" is '"><img src=x onerror=window.PWN=1>';
reset role;
