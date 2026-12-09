DO $$ DECLARE i int; p int; BEGIN
FOR i IN 1..250 LOOP p:=greatest(1,(i/4)); EXECUTE format('CREATE TABLE tablo_%s(id int primary key, ad text, ust_id int %s)', i, CASE WHEN i>1 THEN format('REFERENCES tablo_%s ON DELETE %s',p,(ARRAY['CASCADE','SET NULL','NO ACTION'])[1+i%3]) ELSE '' END);
EXECUTE format('INSERT INTO tablo_%s SELECT g,''kayit ''||g,%s FROM generate_series(1,5) g',i,CASE WHEN i>1 THEN 'g' ELSE 'null' END); END LOOP; END $$;
CREATE TABLE tk_parsel(id int primary key, t_id int references tablo_1);
