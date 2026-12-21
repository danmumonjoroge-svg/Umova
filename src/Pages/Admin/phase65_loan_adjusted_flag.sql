-- Flags rescheduled / restructured loans in arrears reporting. Requires phase60-64. Safe to re-run.
create or replace view public.loan_arrears_summary with (security_invoker = true) as
select a.loan_id, a.member_no, a.loan_type, a.status,
  coalesce(current_date - min(s.due_date) filter (where s.due_date < current_date and s.total_paid < s.total_due), 0) as days_overdue,
  coalesce(sum(s.total_due - s.total_paid) filter (where s.due_date < current_date), 0) as amount_overdue,
  sum(s.principal_due - s.principal_paid) as principal_outstanding,
  sum(s.interest_due - s.interest_paid) as interest_scheduled_unpaid,
  min(s.due_date) filter (where s.due_date >= current_date and s.total_paid < s.total_due) as next_due_date,
  (select j.kind from public.loan_adjustments j where j.loan_id = a.loan_id and j.kind in ('reschedule','restructure')
     order by j.created_at desc limit 1) as adjusted
from public.loan_account a
join public.loan_repayment_schedule s on s.loan_id = a.loan_id and s.superseded_at is null and s.status <> 'waived'
group by a.loan_id, a.member_no, a.loan_type, a.status;
grant select on public.loan_arrears_summary to authenticated;
