create table tk_parsel(id int primary key, customer_id int references customers, il text);
create table tk_hisse(id int primary key, parsel_id int references tk_parsel on delete cascade);
create table "TK_Log"(customer_id int);
insert into tk_parsel values(1,10,'Ankara'); insert into tk_hisse values(1,1),(2,1);
