-- 0005_market_seed_reference.sql   (Umova Market, part 5 of 5: reference data only: categories and places)
-- Safe to run on a real database: it inserts NO sellers, products or prices. Re-runnable. The place list is a small FIRST DRAFT of Kenyan towns and well-known areas
-- so the manual location picker works without a map service; a real geocoder or a fuller gazetteer should replace it (see README).
INSERT INTO market_categories (slug, name, sort) VALUES
  ('groceries','Groceries & Food',10), ('electronics','Electronics',20), ('fashion-beauty','Fashion & Beauty',30), ('hardware','Hardware & Building',40), ('home','Home & Living',50),
  ('health','Health & Pharma',60), ('sports','Sports & Outdoors',70), ('automotive','Automotive',80), ('baby-kids','Baby & Kids',90), ('other','Other',100)
ON CONFLICT (slug) DO NOTHING;
INSERT INTO market_places (name, county, kind, latitude, longitude) VALUES
  ('Nairobi CBD','Nairobi','TOWN',-1.286389,36.817223), ('Westlands','Nairobi','ESTATE',-1.268300,36.811100), ('Kilimani','Nairobi','ESTATE',-1.290000,36.783300), ('Kasarani','Nairobi','ESTATE',-1.221500,36.898000),
  ('Embakasi','Nairobi','ESTATE',-1.319000,36.896000), ('Eastleigh','Nairobi','ESTATE',-1.274000,36.847000), ('Karen','Nairobi','ESTATE',-1.319000,36.707000), ('Gikomba Market','Nairobi','LANDMARK',-1.284000,36.841000),
  ('Jomo Kenyatta Airport','Nairobi','LANDMARK',-1.319167,36.927778), ('Kikuyu','Kiambu','TOWN',-1.246000,36.663000), ('Sigona','Kiambu','ESTATE',-1.231000,36.640000), ('Thika','Kiambu','TOWN',-1.033300,37.069300),
  ('Ruiru','Kiambu','TOWN',-1.150000,36.960000), ('Limuru','Kiambu','TOWN',-1.108000,36.642000), ('Kiambu Town','Kiambu','TOWN',-1.171400,36.835600), ('Kitengela','Kajiado','TOWN',-1.472000,36.959000),
  ('Ngong','Kajiado','TOWN',-1.352000,36.658000), ('Rongai','Kajiado','TOWN',-1.396000,36.763000), ('Machakos','Machakos','TOWN',-1.516700,37.266700), ('Mombasa','Mombasa','TOWN',-4.043500,39.668200),
  ('Nakuru','Nakuru','TOWN',-0.303100,36.080000), ('Naivasha','Nakuru','TOWN',-0.717200,36.431000), ('Eldoret','Uasin Gishu','TOWN',0.514300,35.269800), ('Kisumu','Kisumu','TOWN',-0.091700,34.767900),
  ('Nyeri','Nyeri','TOWN',-0.420100,36.947600), ('Meru','Meru','TOWN',0.047000,37.649800), ('Kakamega','Kakamega','TOWN',0.282700,34.751900), ('Garissa','Garissa','TOWN',-0.453200,39.646000),
  ('Malindi','Kilifi','TOWN',-3.219100,40.116900), ('Kericho','Kericho','TOWN',-0.367700,35.283100)
ON CONFLICT (name, county) DO NOTHING;
