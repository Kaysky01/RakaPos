ALTER TABLE penarikan_saldo
    DROP FOREIGN KEY fk_ps_ke_store,
    DROP KEY idx_penarikan_ke,
    DROP COLUMN ke_store_id;
