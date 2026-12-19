-- =============================================================================
-- 00_setup.sql  -  run as SYS AS SYSDBA in the pluggable database (FREEPDB1)
--
-- Application schema, a read-only reporting role and directory objects.
-- Idempotent: drops and recreates so CI starts clean.
--   &1  password for the application schema and the reader account
--   &2  absolute path of the repository inside the database host/container
-- =============================================================================
WHENEVER SQLERROR EXIT SQL.SQLCODE
SET ECHO OFF FEEDBACK ON VERIFY OFF SERVEROUTPUT ON
DEFINE app_pw   = '&1'
DEFINE repo_dir = '&2'

PROMPT == dropping previous build
BEGIN
  FOR u IN (SELECT username FROM dba_users WHERE username IN ('CIO', 'CIO_REPORTER')) LOOP
    EXECUTE IMMEDIATE 'DROP USER ' || u.username || ' CASCADE';
  END LOOP;
  FOR r IN (SELECT role FROM dba_roles WHERE role = 'CIO_READ') LOOP
    EXECUTE IMMEDIATE 'DROP ROLE ' || r.role;
  END LOOP;
END;
/

PROMPT == application owner
CREATE USER cio IDENTIFIED BY "&app_pw" DEFAULT TABLESPACE users QUOTA UNLIMITED ON users;
GRANT CREATE SESSION, CREATE TABLE, CREATE VIEW, CREATE PROCEDURE, CREATE SEQUENCE,
      CREATE TYPE, CREATE SYNONYM, CREATE MATERIALIZED VIEW TO cio;

PROMPT == directory objects: publisher snapshots (read), loader logs (write)
CREATE OR REPLACE DIRECTORY cio_raw AS '&repo_dir/data/raw';
CREATE OR REPLACE DIRECTORY cio_log AS '&repo_dir/data/oracle_log';
GRANT READ ON DIRECTORY cio_raw TO cio;
GRANT READ, WRITE ON DIRECTORY cio_log TO cio;

PROMPT == read-only reporting account (grants on views are made by 06_security.sql)
CREATE ROLE cio_read;
CREATE USER cio_reporter IDENTIFIED BY "&app_pw";
GRANT CREATE SESSION, cio_read TO cio_reporter;

PROMPT == setup complete
EXIT
