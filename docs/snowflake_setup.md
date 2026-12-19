# Running the Snowflake job

The `snowflake` CI job loads the committed snapshots into Snowflake, runs
the same model files natively, runs the data contracts there, and compares
every mart with the DuckDB build value by value. Until the secrets below
exist, the job reports a notice and skips.

The job authenticates as a **service user with an RSA key pair**. Passwords
are not supported by `src/cio/snowflake_run.py`, and no credential is ever
committed.

## 1. Create the objects (once, as an administrator)

In a Snowsight worksheet, as `ACCOUNTADMIN`, run
[`sql/snowflake/00_setup.sql`](../sql/snowflake/00_setup.sql). It creates the
`CIO_WH` warehouse (X-Small, 60-second auto-suspend), the `CIO_OPEN_DATA`
database with `RAW`, `STAGING` and `MARTS` schemas, the file format and
stage, the `CIO_TRANSFORMER` and `CIO_READER` roles, and a 5-credit monthly
resource monitor that suspends the warehouse.

## 2. Make a key pair (on your machine)

```bash
openssl genrsa 2048 | openssl pkcs8 -topk8 -inform PEM -out cio_ci_key.p8 -nocrypt
openssl rsa -in cio_ci_key.p8 -pubout -out cio_ci_key.pub
```

Keep `cio_ci_key.p8` private. `.gitignore` excludes `*.p8` and `*.pem`.

## 3. Create the service user

Paste the public key body without the BEGIN and END lines:

```sql
USE ROLE SECURITYADMIN;
CREATE USER IF NOT EXISTS CIO_CI
  TYPE = SERVICE
  DEFAULT_ROLE = CIO_TRANSFORMER
  DEFAULT_WAREHOUSE = CIO_WH
  RSA_PUBLIC_KEY = 'MIIBIjANBgkqh...';
GRANT ROLE CIO_TRANSFORMER TO USER CIO_CI;
```

## 4. Add the GitHub secrets

The account identifier is `orgname-accountname`. Snowsight shows it under
**Admin → Accounts**, or run `SELECT CURRENT_ORGANIZATION_NAME() || '-' || CURRENT_ACCOUNT_NAME();`.
A bare locator such as `ab12345` also needs its region, for example
`ab12345.ca-central-1.aws`.

```bash
gh secret set SNOWFLAKE_ACCOUNT --body "myorg-myaccount"
gh secret set SNOWFLAKE_USER --body "CIO_CI"
gh secret set SNOWFLAKE_PRIVATE_KEY < cio_ci_key.p8
```

Optional repository *variables* (not secrets) override the defaults:
`SNOWFLAKE_ROLE`, `SNOWFLAKE_WAREHOUSE`, `SNOWFLAKE_DATABASE`.

## 5. Run it

```bash
gh workflow run CI
```

The job uploads `outputs/snowflake/comparison.json`, which records rows
loaded by `COPY INTO`, the models run, contract results on Snowflake, and,
for each mart, row counts and cell differences against DuckDB. The account
locator is removed before the file is written.

Locally, export the same variables and run `cio snowflake` after
`pip install -e ".[snowflake]"`.

## If a password was ever shared

Rotate it in Snowsight (**Admin → Users & Roles**) before anything else.
Then consider disabling password sign-in for any user that only automation
uses.
