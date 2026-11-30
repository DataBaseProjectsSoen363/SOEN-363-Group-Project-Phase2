===== RECORD COUNT =====
224

===== SHAPE =====
(224, 5)

===== FIELD NAMES =====
['id', 'admission_ref', 'name', 'Date', 'SurgeonId']

===== DATA TYPES =====
id                 int64
admission_ref      int64
name                 str
Date                 str
SurgeonId        float64

===== MISSING VALUES =====
id               0
admission_ref    0
name             0
Date             0
SurgeonId        3

===== HIDDEN MISSING VALUES (String 'N/A') =====
id               0
admission_ref    0
name             0
Date             0
SurgeonId        0

===== DUPLICATE ROWS =====
0

===== SAMPLE RECORDS =====
      id  admission_ref             name                 Date  SurgeonId
201  202           1086     Appendectomy  2026-04-23T22:00:00       14.0
42    43            253             CABG  2026-06-12T02:00:00        8.0
166  167            883             CABG  2026-07-22T22:00:00        3.0
95    96            502  Cholecystectomy  2026-01-10T00:00:00       10.0
81    82            425             CABG  2026-07-13T01:00:00        5.0

===== SUMMARY STATISTICS =====
                id  admission_ref          name                 Date   SurgeonId
count   224.000000     224.000000           224                  224  221.000000
unique         NaN            NaN             3                  221         NaN
top            NaN            NaN  Appendectomy  2026-06-05T15:00:00         NaN
freq           NaN            NaN            77                    2         NaN
mean    112.500000     606.209821           NaN                  NaN    7.597285
std      64.807407     350.035022           NaN                  NaN    4.283774
min       1.000000       2.000000           NaN                  NaN    1.000000
25%      56.750000     311.500000           NaN                  NaN    4.000000
50%     112.500000     617.000000           NaN                  NaN    7.000000
75%     168.250000     889.750000           NaN                  NaN   11.000000
max     224.000000    1194.000000           NaN                  NaN   15.000000
