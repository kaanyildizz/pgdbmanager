-- Netcad Dashboards tables: hidden by default when a schema holds at least 5 of the known names.
create schema netdash;
create table netdash.dashboard(id int primary key, ad text);
create table netdash.charts(id int primary key, dashboard_id int references netdash.dashboard);
create table netdash.groups(id int primary key);
create table netdash."nd_foreignKeys"(id int primary key);
create table netdash.nd_agenda(id int primary key);
create table netdash.notlar(id int primary key);-- not a Dashboards name: stays in view
create table public.columns(id int primary key);-- a Dashboards name alone in another schema: stays in view
insert into netdash.dashboard values(1, 'Ana pano'); insert into netdash.charts values(1, 1);
