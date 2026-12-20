"""Reviewed DML metadata repairs for the static-cover importer."""

DINGZHEN = "b9ad793e6f4b81bea7b8f09588c1d26e135311c9d309dc1828a8e806d04dd18a"
DOATZ = "b5bcb7c13741d148432950664a8bd036f4abccafd10b5cd333d0f1c0d4d20789"
SHIKIURA = "6a503b892d0fd4a89d1ccc9e7011630d3eef00aae83202f4eea6ea375036701d"
BLANKS = {(DINGZHEN, 7867): (63,), (DINGZHEN, 7870): (49,), (DOATZ, 3310): (62, 63, 64, 65)}
# The missing lyric references and absence of AET cues are properties of these charts.
CHARTS = {
    (DINGZHEN, 7867): "d23905c995bbf93cdc026db9d082492b129a69783254ec35173c393ea08e171a",
    (DINGZHEN, 7870): "0174e3eb724c3f40d05ea1babdb7d29a9e6965af14a7d5f9d75edd86d6ba12fa",
    (DOATZ, 3310): "dadd3d4c89cf7f7a5de460a6560f0711137658b326bda6261c70809db11973ae",
    (DOATZ, 3355): "ef97701f89daa71e52c7a5e1ffa4b62c11b6fdd1895f262ea18e52e9fceae498",
}
