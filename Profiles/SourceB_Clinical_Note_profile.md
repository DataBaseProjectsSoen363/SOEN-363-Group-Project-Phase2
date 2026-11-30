===== RECORD COUNT =====
1053

===== SHAPE =====
(1053, 6)

===== FIELD NAMES =====
['note_id', 'visit_id', 'author_mrn', 'note_format', 'created_datetime', 'note_text']

===== DATA TYPES =====
note_id             int64
visit_id            int64
author_mrn            str
note_format           str
created_datetime      str
note_text             str

===== MISSING VALUES =====
note_id              0
visit_id             0
author_mrn           0
note_format          0
created_datetime     0
note_text           29

===== HIDDEN MISSING VALUES (String 'N/A') =====
note_id             0
visit_id            0
author_mrn          0
note_format         0
created_datetime    0
note_text           0

===== DUPLICATE ROWS =====
0

===== SAMPLE RECORDS =====
     note_id  visit_id author_mrn        note_format  created_datetime                                                                                                                                                                                                                                      note_text
176      177       203  MRN-10006          Narrative  17/03/2026 23:00  Subjective: Patient presents with acute discomfort.\r\nObjective: Vitals show mild elevation. Patient is alert.\r\nAssessment: Suspected acute condition requiring observation.\r\nPlan: Admit for further testing and continuous monitoring.
516      517       594  MRN-10004               SOAP  27/04/2026 09:00  Subjective: Patient presents with acute discomfort.\r\nObjective: Vitals show mild elevation. Patient is alert.\r\nAssessment: Suspected acute condition requiring observation.\r\nPlan: Admit for further testing and continuous monitoring.
195      196       225  MRN-10014  Discharge Summary  23/04/2026 07:00  Subjective: Patient presents with acute discomfort.\r\nObjective: Vitals show mild elevation. Patient is alert.\r\nAssessment: Suspected acute condition requiring observation.\r\nPlan: Admit for further testing and continuous monitoring.
640      641       733  MRN-10015          Narrative  04/01/2026 07:00  Subjective: Patient presents with acute discomfort.\r\nObjective: Vitals show mild elevation. Patient is alert.\r\nAssessment: Suspected acute condition requiring observation.\r\nPlan: Admit for further testing and continuous monitoring.
573      574       660  MRN-10012  Discharge Summary  11/02/2026 19:00  Subjective: Patient presents with acute discomfort.\r\nObjective: Vitals show mild elevation. Patient is alert.\r\nAssessment: Suspected acute condition requiring observation.\r\nPlan: Admit for further testing and continuous monitoring.

===== SUMMARY STATISTICS =====
           note_id     visit_id author_mrn note_format  created_datetime                                                                                                                                                                                                                                      note_text
count   1053.00000  1053.000000       1053        1053              1053                                                                                                                                                                                                                                           1024
unique         NaN          NaN         15           3               959                                                                                                                                                                                                                                              1
top            NaN          NaN  MRN-10002        SOAP  28/08/2026 06:00  Subjective: Patient presents with acute discomfort.\r\nObjective: Vitals show mild elevation. Patient is alert.\r\nAssessment: Suspected acute condition requiring observation.\r\nPlan: Admit for further testing and continuous monitoring.
freq           NaN          NaN         87         359                 3                                                                                                                                                                                                                                           1024
mean     527.00000   874.622032        NaN         NaN               NaN                                                                                                                                                                                                                                            NaN
std      304.11922  1626.109066        NaN         NaN               NaN                                                                                                                                                                                                                                            NaN
min        1.00000     1.000000        NaN         NaN               NaN                                                                                                                                                                                                                                            NaN
25%      264.00000   304.000000        NaN         NaN               NaN                                                                                                                                                                                                                                            NaN
50%      527.00000   619.000000        NaN         NaN               NaN                                                                                                                                                                                                                                            NaN
75%      790.00000   922.000000        NaN         NaN               NaN                                                                                                                                                                                                                                            NaN
max     1053.00000  9999.000000        NaN         NaN               NaN                                                                                                                                                                                                                                            NaN
