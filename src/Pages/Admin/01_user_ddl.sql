create table public.loan_application (
  id uuid not null default gen_random_uuid (),
  amount numeric null, date timestamp without time zone not null default now(),
  description text null, status text null, amount_requested numeric null, months numeric null,
  interest_rate numeric null, purpose text null, member_no text not null,
  approved text null default 'pending', disbursed_at timestamp without time zone null,
  created_at timestamp with time zone null, duration numeric null, loan_type text null,
  monthly_installment numeric null, total_interest numeric null, total_repayable numeric null,
  insurance_fee numeric null, application_id text null, loan_id text null, workflow_status text null,
  updated_at timestamp with time zone not null default now(), reference_code varchar null,
  constraint loan_application_pkey primary key (id),
  constraint loan_application_application_id_key unique (application_id),
  constraint loan_application_loan_id_key unique (loan_id));
create table public.loan_account (
  id uuid not null default gen_random_uuid (), loan_id text not null, application_id uuid not null,
  member_no text not null, loan_type text null, principal numeric(14, 2) not null,
  interest_rate numeric(6, 3) null, duration numeric null, monthly_installment numeric(14, 2) null,
  total_interest numeric(14, 2) null, total_repayable numeric(14, 2) null,
  outstanding_balance numeric(14, 2) not null, arrears_days numeric null default 0,
  status text not null default 'active', disbursed_at timestamp with time zone not null default now(),
  matures_on date null, created_at timestamp with time zone not null default now(),
  updated_at timestamp with time zone not null default now(),
  constraint loan_account_pkey primary key (id),
  constraint loan_account_loan_id_key unique (loan_id),
  constraint loan_account_application_id_fkey foreign KEY (application_id) references loan_application (id),
  constraint loan_account_member_no_fkey foreign KEY (member_no) references members (member_no),
  constraint loan_account_status_check check (status = any (array['active','completed','closed','written_off','legal_recovery','auction','restructured','refinanced'])));
create trigger trg_loan_account_updated_at BEFORE update on loan_account for EACH row execute FUNCTION set_updated_at ();
