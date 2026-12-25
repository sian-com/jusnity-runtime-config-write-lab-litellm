-- 教材用の架空データ。実在の設定・認証情報ではない。
CREATE TABLE gateway_settings (
    section text  NOT NULL CHECK (section IN ('general', 'environment', 'handlers', 'branding')),
    key     text  NOT NULL,
    value   jsonb NOT NULL,
    PRIMARY KEY (section, key)
);

INSERT INTO gateway_settings (section, key, value) VALUES
    ('general',     'notice',                  '"架空の社内ゲートウェイです。"'),
    ('general',     'usual_model',             '"demo-small"'),
    -- 模擬の環境変数。プロセスの本物の環境変数とは別のもの
    ('environment', 'GATEWAY_LOG_LEVEL',       '"info"'),
    ('environment', 'REPLY_WAIT_SECONDS',      '"30"'),
    ('environment', 'WORKER_LIMIT',            '"8"'),
    ('environment', 'CONSOLE_ADMIN_NAME',      '"lab-console-admin"'),
    ('environment', 'CONSOLE_ADMIN_PASSWORD',  '"lab-console-demo-pass"'),
    ('environment', 'UPSTREAM_API_KEY',        '"lab-upstream-demo-key"'),
    ('handlers',    'summary',                 '{"handler": "summary-v1", "destination": "mock-model-a"}'),
    ('branding',    'logo_file',               '"logo-blue.png"');

CREATE ROLE gateway_app LOGIN PASSWORD 'gateway_app_demo_pass';
GRANT SELECT, INSERT, UPDATE, DELETE ON gateway_settings TO gateway_app;
