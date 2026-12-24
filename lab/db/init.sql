-- Runs once, the first time the PostgreSQL container starts.
-- Fake data only: this is what an attacker would be after in the demo.

CREATE TABLE items (
    id    serial PRIMARY KEY,
    name  text          NOT NULL,
    price numeric(8, 2) NOT NULL
);

INSERT INTO items (name, price) VALUES
    ('keyboard', 29.90),
    ('monitor', 149.00),
    ('usb cable', 4.50);

CREATE TABLE customers (
    id        serial PRIMARY KEY,
    full_name text NOT NULL,
    email     text NOT NULL,
    card_last4 char(4) NOT NULL
);

INSERT INTO customers (full_name, email, card_last4) VALUES
    ('Alice Example', 'alice@example.test', '4242'),
    ('Bob Example',   'bob@example.test',   '1881'),
    ('Chloe Example', 'chloe@example.test', '0005');
