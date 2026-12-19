* Encoding: UTF-8.
* Run every step in order, from the repository root:.
*   pspp -o outputs/spss/pspp_output.csv spss/00_run_all.sps.

INSERT FILE='spss/01_import_and_define.sps' SYNTAX=INTERACTIVE ERROR=STOP.
INSERT FILE='spss/02_weighted_tables.sps' SYNTAX=INTERACTIVE ERROR=STOP.
INSERT FILE='spss/03_logistic.sps' SYNTAX=INTERACTIVE ERROR=STOP.
