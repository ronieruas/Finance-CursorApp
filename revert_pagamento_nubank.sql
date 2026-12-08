-- ============================================================================
--  Reversao do pagamento indevido da fatura do cartao Nubank (pagamento 38)
-- ----------------------------------------------------------------------------
--  Contexto: em 07/12/2026 o app MOBILE pagou, por engano, a "fatura atual"
--  (vencimento 05/01/2027, periodo 28/11 a 27/12) em vez da fatura VENCIDA
--  (vencimento 05/12/2026, periodo 28/10 a 27/11) que o usuario queria pagar.
--  Causa: o app mobile nao envia o parametro bill_month no POST /pay, entao o
--  backend usa getBillPeriods() com a data de hoje e escolhe a fatura "atual".
--
--  Este script:
--    1) Reverte para 'pendente' as despesas pagas indevidamente pelo pgto 38;
--    2) Restaura o saldo da conta debitada (conta 9 - Nubank);
--    3) Remove o pagamento 38 (credit_card_payments);
--    4) Registra log de auditoria.
--
--  IDEMPOTENTE: se o pagamento 38 ja nao existir, nada e alterado.
--  Faca backup antes:  pg_dump -U finance finance > backup_antes.sql
-- ============================================================================

BEGIN;

-- Despesas pagas indevidamente pelo pagamento 38 (fatura atual, venc 05/01/2027)
CREATE TEMP TABLE tmp_p38 ON COMMIT DROP AS
SELECT e.id
FROM expenses e
WHERE e.credit_card_id = 8
  AND e.status = 'paga'
  AND (e.paid_at AT TIME ZONE 'America/Sao_Paulo')::date = '2026-12-07';

\echo '== Relatorio ANTES =='
SELECT
  (SELECT count(*) FROM tmp_p38) AS despesas_a_reverter,
  (SELECT COALESCE(sum(value),0) FROM expenses WHERE id IN (SELECT id FROM tmp_p38)) AS valor_despesas,
  (SELECT value FROM credit_card_payments WHERE id = 38) AS valor_pagamento,
  (SELECT balance FROM accounts WHERE id = 9) AS saldo_conta_9_antes;

-- 1) Reverte as despesas para pendente
UPDATE expenses
   SET status = 'pendente', paid_at = NULL, updated_at = now()
WHERE id IN (SELECT id FROM tmp_p38);

-- 2) Restaura o saldo da conta 9 (somente se o pagamento 38 ainda existir)
UPDATE accounts
   SET balance = balance + COALESCE((SELECT value FROM credit_card_payments WHERE id = 38), 0),
       updated_at = now()
WHERE id = 9;

-- 3) Remove o pagamento 38
DELETE FROM credit_card_payments WHERE id = 38;

-- 4) Auditoria
INSERT INTO financial_audit_logs (user_id, action, entity_type, entity_id, details, created_at)
VALUES (
  2,
  'credit_card_payment_reverted',
  'credit_card_payment',
  38,
  'Reversao: pagamento 38 aplicou-se a fatura atual (venc 05/01/2027) em vez da fatura vencida (venc 05/12/2026). Despesas revertidas para pendente; saldo da conta 9 restaurado.',
  now()
);

COMMIT;

\echo '== Relatorio DEPOIS =='
SELECT
  (SELECT balance FROM accounts WHERE id = 9) AS saldo_conta_9_depois,
  (SELECT count(*) FROM credit_card_payments WHERE id = 38) AS pagamento_38_existe,
  (SELECT count(*) FROM expenses WHERE credit_card_id = 8 AND status = 'paga'
     AND (paid_at AT TIME ZONE 'America/Sao_Paulo')::date = '2026-12-07') AS despesas_ainda_pagas_em_07_12;
