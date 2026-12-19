* Encoding: UTF-8.
* =============================================================================.
* 02_weighted_tables.sps
* Frequency-weighted tables of influenza vaccination. With COUNT as the
* weight, each cell contributes its effective respondents. The weighted
* proportion vaccinated in a group is then the n_eff-weighted mean of the
* published cell percents, the precision-weighted pooled estimate.
* =============================================================================.

GET FILE='outputs/spss/flu_cells.sav'.
WEIGHT BY count.

CROSSTABS
  /TABLES=age_group BY vaccinated
  /CELLS=COUNT ROW
  /STATISTICS=CHISQ.

* Proportion vaccinated by age group (exported for the cross-check).
DATASET DECLARE by_age.
AGGREGATE
  /OUTFILE=by_age
  /BREAK=age_code
  /p_vacc = MEAN(vaccinated)
  /n_eff = N.
DATASET ACTIVATE by_age.
FORMATS p_vacc (F12.10) n_eff (F12.0).
SAVE TRANSLATE /OUTFILE='outputs/spss/flu_by_age.csv' /TYPE=CSV /FIELDNAMES /REPLACE.

* By province and year: the series a provincial dashboard shows.
GET FILE='outputs/spss/flu_cells.sav'.
WEIGHT BY count.
DATASET DECLARE by_prov_year.
AGGREGATE
  /OUTFILE=by_prov_year
  /BREAK=geo_code ref_year
  /p_vacc = MEAN(vaccinated)
  /n_eff = N.
DATASET ACTIVATE by_prov_year.
FORMATS p_vacc (F12.10) n_eff (F12.0).
SAVE TRANSLATE /OUTFILE='outputs/spss/flu_by_province_year.csv' /TYPE=CSV /FIELDNAMES /REPLACE.
