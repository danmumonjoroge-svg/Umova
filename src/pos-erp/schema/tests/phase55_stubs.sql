-- SCRATCH-ONLY extras for phase55 on top of phase35_stubs.sql + phase36_stubs.sql (shape taken from scanner_schema.sql). Never run on a real database.
CREATE TABLE IF NOT EXISTS lb_product_barcodes (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), tenant_id uuid, product_id uuid, barcode text NOT NULL,
  barcode_type text DEFAULT 'UNIT', pack_quantity numeric DEFAULT 1, status text DEFAULT 'ACTIVE');
