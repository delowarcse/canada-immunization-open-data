* Encoding: UTF-8.
* =============================================================================.
* 01_import_and_define.sps
* Reads the CCHS influenza cells (written by r/run.R analyze from the marts):
* one row per province x year x age group x sex x outcome, with COUNT the
* effective number of respondents, n_eff = p(1-p) / Var(p), recovered from
* Statistics Canada's published 95% limits.
* Builds the data dictionary and the indicator variables the models use, and
* saves outputs/spss/flu_cells.sav.
* Run from the repository root:  pspp spss/00_run_all.sps
* =============================================================================.

GET DATA
  /TYPE=TXT
  /FILE='data/spss/flu_cells_long.csv'
  /ENCODING='UTF-8'
  /ARRANGEMENT=DELIMITED
  /DELCASE=LINE
  /FIRSTCASE=2
  /DELIMITERS=","
  /QUALIFIER='"'
  /VARIABLES=
    cell_id    F6.0
    ref_year   F4.0
    geo_code   A2
    age_code   A6
    sex_code   A1
    pct        F5.1
    vaccinated F1.0
    count      F8.0.
EXECUTE.

* Numeric codes for tabulation.
RECODE geo_code ('NL'=10) ('PE'=11) ('NS'=12) ('NB'=13) ('QC'=24) ('ON'=35) ('MB'=46)
  ('SK'=47) ('AB'=48) ('BC'=59) INTO province.
RECODE age_code ('A12_17'=1) ('A18_34'=2) ('A35_49'=3) ('A50_64'=4) ('A65P'=5) INTO age_group.
RECODE sex_code ('F'=1) ('M'=2) INTO sex.
FORMATS province (F2.0) age_group sex (F1.0).

VARIABLE LABELS
  cell_id    'Published cell (province x year x age x sex)'
  ref_year   'Reference year'
  pct        'Published percent vaccinated in the cell'
  vaccinated 'Influenza vaccine in the past 12 months'
  count      'Effective respondents (from published 95% CI)'
  province   'Province'
  age_group  'Age group'
  sex        'Sex'.

VALUE LABELS
  vaccinated 0 'No' 1 'Yes'
  /province 10 'Newfoundland and Labrador' 11 'Prince Edward Island' 12 'Nova Scotia'
    13 'New Brunswick' 24 'Quebec' 35 'Ontario' 46 'Manitoba' 47 'Saskatchewan'
    48 'Alberta' 59 'British Columbia'
  /age_group 1 '12 to 17' 2 '18 to 34' 3 '35 to 49' 4 '50 to 64' 5 '65 and over'
  /sex 1 'Female' 2 'Male'.

VARIABLE LEVEL cell_id geo_code age_code sex_code province age_group sex (NOMINAL)
  /vaccinated (NOMINAL) /ref_year (ORDINAL) /pct count (SCALE).

* Indicator variables, reference categories as in R: 18-34, female,
* Ontario, 2015. Kept unlabelled so the PSPP tables show the names R maps.
COMPUTE a12_17 = (age_code = 'A12_17').
COMPUTE a35_49 = (age_code = 'A35_49').
COMPUTE a50_64 = (age_code = 'A50_64').
COMPUTE a65p   = (age_code = 'A65P').
COMPUTE male   = (sex_code = 'M').
COMPUTE nl = (geo_code = 'NL').
COMPUTE pe = (geo_code = 'PE').
COMPUTE ns = (geo_code = 'NS').
COMPUTE nb = (geo_code = 'NB').
COMPUTE qc = (geo_code = 'QC').
COMPUTE mb = (geo_code = 'MB').
COMPUTE sk = (geo_code = 'SK').
COMPUTE ab = (geo_code = 'AB').
COMPUTE bc = (geo_code = 'BC').
COMPUTE y2016 = (ref_year = 2016).
COMPUTE y2017 = (ref_year = 2017).
COMPUTE y2018 = (ref_year = 2018).
COMPUTE y2019 = (ref_year = 2019).
COMPUTE y2020 = (ref_year = 2020).
COMPUTE y2022 = (ref_year = 2022).
FORMATS a12_17 TO y2022 (F1.0).
EXECUTE.

SAVE OUTFILE='outputs/spss/flu_cells.sav'.
