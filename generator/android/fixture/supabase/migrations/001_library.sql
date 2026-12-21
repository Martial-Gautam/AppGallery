create table authors (id text primary key, name text not null);
create table books (id uuid primary key, author_id text not null references authors(id), created_at timestamp not null);
