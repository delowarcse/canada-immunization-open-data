-- Conformed dimensions for the star schema (MARTS).

CREATE OR REPLACE TABLE MARTS.DIM_GEOGRAPHY AS
SELECT * FROM (VALUES
    ('Canada',                          'CA',   'Canada',    'National', 0),
    ('Canada (excluding territories)',  'CAXT', 'Canada',    'National', 1),
    ('Newfoundland and Labrador',       'NL',   'Atlantic',  'Province', 10),
    ('Prince Edward Island',            'PE',   'Atlantic',  'Province', 11),
    ('Nova Scotia',                     'NS',   'Atlantic',  'Province', 12),
    ('New Brunswick',                   'NB',   'Atlantic',  'Province', 13),
    ('Quebec',                          'QC',   'Quebec',    'Province', 24),
    ('Ontario',                         'ON',   'Ontario',   'Province', 35),
    ('Manitoba',                        'MB',   'Prairies',  'Province', 46),
    ('Saskatchewan',                    'SK',   'Prairies',  'Province', 47),
    ('Alberta',                         'AB',   'Prairies',  'Province', 48),
    ('British Columbia',                'BC',   'British Columbia', 'Province', 59),
    ('Yukon',                           'YT',   'Territories', 'Territory', 60),
    ('Northwest Territories',           'NT',   'Territories', 'Territory', 61),
    ('Nunavut',                         'NU',   'Territories', 'Territory', 62)
) AS G (GEO_NAME, GEO_CODE, REGION, GEO_LEVEL, SORT_ORDER);

CREATE OR REPLACE TABLE MARTS.DIM_COHORT AS
SELECT * FROM (VALUES
    ('AGE02', 'Children aged 2',    'Recommended vaccines for 2-year-old children',  1),
    ('AGE07', 'Children aged 7',    'Recommended vaccines for 7-year-old children',  2),
    ('AGE14', 'Adolescents aged 14', 'Recommended vaccines for 14-year-old children', 3),
    ('AGE17', 'Adolescents aged 17', 'Recommended vaccines for 17-year-old children', 4),
    ('PREG',  'Pregnancy',          'Recommended vaccines during pregnancy',         5)
) AS C (COHORT_CODE, COHORT_LABEL, TARGET_POPULATION, SORT_ORDER);

-- Status codes used by Statistics Canada tables.
CREATE OR REPLACE TABLE MARTS.DIM_STATUS AS
SELECT * FROM (VALUES
    ('OK', 'Published without qualification', TRUE),
    ('E',  'Use with caution',                  TRUE),
    ('F',  'Too unreliable to be published',    FALSE),
    ('..', 'Not available for a specific reference period', FALSE),
    ('x',  'Suppressed to meet confidentiality requirements', FALSE)
) AS S (STATUS_CODE, STATUS_LABEL, IS_PUBLISHED);

-- National coverage goals by 2025 (Public Health Agency of Canada,
-- "Vaccination coverage goals and vaccine preventable disease reduction
-- targets by 2025"). GOAL_ROLE says how the goal attaches to the cNICS
-- antigen: INDICATOR when the page names it as the measure, SAME_VACCINE
-- when the antigen is delivered by the same vaccine as the indicator (the
-- page measures the MMR goal at age 2 with mumps coverage).
CREATE OR REPLACE TABLE MARTS.DIM_COVERAGE_GOAL AS
SELECT V.*, 'https://www.canada.ca/en/public-health/services/immunization-vaccine-priorities/'
            || 'national-immunization-strategy/vaccination-coverage-goals-vaccine-preventable-'
            || 'diseases-reduction-targets-2025.html' AS GOAL_SOURCE_URL
FROM (VALUES
    ('AGE02', 'Diphtheria',                          95.0, 'INDICATOR',    '4 doses DTaP/Hib by 2 years'),
    ('AGE02', 'Tetanus',                             95.0, 'INDICATOR',    '4 doses DTaP/Hib by 2 years'),
    ('AGE02', 'Pertussis (whooping cough)',          95.0, 'INDICATOR',    '4 doses DTaP/Hib by 2 years'),
    ('AGE02', 'Haemophilus influenzae type B (Hib)', 95.0, 'INDICATOR',    '4 doses DTaP/Hib by 2 years'),
    ('AGE02', 'Polio',                               95.0, 'INDICATOR',    '3 doses polio by 2 years'),
    ('AGE02', 'Hepatitis B',                         95.0, 'INDICATOR',    '3 doses hepatitis B by 2 years (child programs)'),
    ('AGE02', 'Mumps',                               95.0, 'INDICATOR',    '1 dose MMR by 2 years, measured by mumps'),
    ('AGE02', 'Measles',                             95.0, 'SAME_VACCINE', '1 dose MMR by 2 years, measured by mumps'),
    ('AGE02', 'Rubella',                             95.0, 'SAME_VACCINE', '1 dose MMR by 2 years, measured by mumps'),
    ('AGE02', 'Varicella',                           95.0, 'INDICATOR',    '1 dose varicella by 2 years'),
    ('AGE02', 'Pneumococcal',                        95.0, 'INDICATOR',    '3 or 4 doses pneumococcal by 2 years'),
    ('AGE02', 'Meningococcal type C',                95.0, 'INDICATOR',    '1 dose meningococcal C by 2 years'),
    ('AGE07', 'Diphtheria',                          95.0, 'INDICATOR',    '5 doses DTaP by 7 years'),
    ('AGE07', 'Tetanus',                             95.0, 'INDICATOR',    '5 doses DTaP by 7 years'),
    ('AGE07', 'Pertussis (whooping cough)',          95.0, 'INDICATOR',    '5 doses DTaP by 7 years'),
    ('AGE07', 'Polio',                               95.0, 'INDICATOR',    '4 doses polio by 7 years'),
    ('AGE07', 'Measles',                             95.0, 'INDICATOR',    '2 doses MMR by 7 years'),
    ('AGE07', 'Mumps',                               95.0, 'INDICATOR',    '2 doses MMR by 7 years'),
    ('AGE07', 'Rubella',                             95.0, 'INDICATOR',    '2 doses MMR by 7 years'),
    ('AGE14', 'Human Papillomavirus (HPV)',          90.0, 'INDICATOR',    '2+ doses HPV measured at 14 years'),
    ('AGE14', 'Hepatitis B',                         90.0, 'INDICATOR',    '1+ dose hepatitis B (cNICS 2019+ measures at 14)'),
    ('AGE17', 'Hepatitis B',                         90.0, 'INDICATOR',    '1+ dose hepatitis B by 17 years'),
    ('AGE17', 'Meningococcal type C',                90.0, 'INDICATOR',    '1 dose meningococcal vaccine by 17 years'),
    ('AGE17', 'Diphtheria, Tetanus, acellular Pertussis (Tdap) booster', 90.0, 'INDICATOR', '1 dose Tdap by 17 years'),
    ('FLU65', 'Influenza',                           80.0, 'INDICATOR',    'Seasonal influenza, adults 65 and older')
) AS V (COHORT_CODE, ANTIGEN, GOAL_PCT, GOAL_ROLE, GOAL_DEFINITION);

CREATE OR REPLACE TABLE MARTS.DIM_YEAR AS
SELECT
    Y.REF_YEAR,
    FLOOR(Y.REF_YEAR / 10) * 10                       AS DECADE,
    IFF(Y.REF_YEAR BETWEEN 2011 AND 2021 AND MOD(Y.REF_YEAR, 2) = 1, TRUE, FALSE) AS IS_CNICS_CYCLE
FROM (
    SELECT DISTINCT REF_YEAR FROM STAGING.STG_CNDSS
    UNION SELECT DISTINCT REF_YEAR FROM STAGING.STG_CNICS
    UNION SELECT DISTINCT REF_YEAR FROM STAGING.STG_CCHS_FLU
) Y
WHERE Y.REF_YEAR IS NOT NULL;
