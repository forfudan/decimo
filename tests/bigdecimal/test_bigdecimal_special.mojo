# ===----------------------------------------------------------------------=== #
# Test BigDecimal special functions (factorial, gamma, lgamma)
# ===----------------------------------------------------------------------=== #

from std import testing

from decimo.bigdecimal.bigdecimal import BigDecimal
from decimo.bigfloat.bigfloat import BigFloat
from decimo.bigint.bigint import BigInt
from decimo.rounding_mode import RoundingMode


def test_factorial_exact() raises:
    """Test exact factorial (precision == 0)."""
    testing.assert_equal(String(BigDecimal(0).factorial()), "1")
    testing.assert_equal(String(BigDecimal(1).factorial()), "1")
    testing.assert_equal(String(BigDecimal(5).factorial()), "120")
    testing.assert_equal(String(BigDecimal(10).factorial()), "3628800")
    testing.assert_equal(
        String(BigDecimal(30).factorial()),
        "265252859812191058636308480000000",
    )


def test_factorial_integer_with_scale() raises:
    """Test that an integer value written with a fractional part (e.g.
    "5.00") is accepted."""
    testing.assert_equal(String(BigDecimal("5.00").factorial()), "120")


def test_factorial_rounded() raises:
    """Test the rounded mode returns `precision` significant digits."""
    testing.assert_equal(
        String(BigDecimal(30).factorial(10)), "2.652528598E+32"
    )


def test_factorial_non_integer_raises() raises:
    """Test that a non-integer argument raises."""
    var raised = False
    try:
        _ = BigDecimal("5.5").factorial()
    except:
        raised = True
    testing.assert_true(raised, "factorial of a non-integer should raise")


def test_factorial_negative_raises() raises:
    """Test that a negative argument raises."""
    var raised = False
    try:
        _ = BigDecimal(-1).factorial()
    except:
        raised = True
    testing.assert_true(raised, "factorial of a negative value should raise")


def test_factorial_too_large_raises() raises:
    """Test that an argument above the cap raises."""
    var raised = False
    try:
        _ = BigDecimal(2_000_000).factorial()  # above the 10^6 cap
    except:
        raised = True
    testing.assert_true(raised, "factorial above the cap should raise")


def test_permutation() raises:
    """Test permutation P(n, k) exact."""
    testing.assert_equal(String(BigDecimal(10).permutation(3)), "720")
    testing.assert_equal(String(BigDecimal(5).permutation(0)), "1")
    testing.assert_equal(String(BigDecimal(5).permutation(7)), "0")  # k > n


def test_permutation_rounded() raises:
    """Test permutation rounded mode."""
    testing.assert_equal(String(BigDecimal(10).permutation(3, 2)), "7.2E+2")


@fieldwise_init
struct _Row(Copyable):
    """An argument, a precision, and the two neighbours of the true value."""

    var x: String
    var precision: Int
    var toward_zero: String
    var away: String
    var nearest_is_away: Bool

    def expected(self, mode: RoundingMode) raises -> BigDecimal:
        """What the true value rounds to under `mode`."""
        var negative = self.away.startswith("-")
        if (
            mode == RoundingMode.ROUND_UP
            or (mode == RoundingMode.ROUND_CEILING and not negative)
            or (mode == RoundingMode.ROUND_FLOOR and negative)
        ):
            return BigDecimal(self.away)
        if (
            mode == RoundingMode.ROUND_DOWN
            or mode == RoundingMode.ROUND_CEILING
            or mode == RoundingMode.ROUND_FLOOR
        ):
            return BigDecimal(self.toward_zero)
        return BigDecimal(
            self.away if self.nearest_is_away else self.toward_zero
        )


@fieldwise_init
struct _Pair(Copyable):
    """Two arguments, a precision, and the two neighbours of the true value."""

    var a: String
    var b: String
    var precision: Int
    var toward_zero: String
    var away: String
    var nearest_is_away: Bool


def _modes() -> List[RoundingMode]:
    """All seven of them."""
    return [
        RoundingMode.ROUND_DOWN,
        RoundingMode.ROUND_UP,
        RoundingMode.ROUND_CEILING,
        RoundingMode.ROUND_FLOOR,
        RoundingMode.ROUND_HALF_UP,
        RoundingMode.ROUND_HALF_DOWN,
        RoundingMode.ROUND_HALF_EVEN,
    ]


def test_gamma_against_the_table() raises:
    """Test every mode against mpmath, next to integers and poles too."""
    var rows: List[_Row] = [
        _Row(
            "0.5",
            28,
            "1.772453850905516027298167483",
            "1.772453850905516027298167484",
            False,
        ),
        _Row(
            "-1.5",
            40,
            "2.363271801207354703064223311121526910396",
            "2.363271801207354703064223311121526910397",
            True,
        ),
        _Row(
            "3.7",
            28,
            "4.170651783796603165393602998",
            "4.170651783796603165393602999",
            True,
        ),
        _Row(
            "100.5",
            28,
            "9.320963104082716608349109809E+156",
            "9.32096310408271660834910981E+156",
            False,
        ),
        _Row(
            "1E+10",
            28,
            "2.325796205673083365104944719E+95657055176",
            "2.32579620567308336510494472E+95657055176",
            True,
        ),
        _Row("0.1", 5, "9.5135", "9.5136", False),
        _Row(
            "28",
            28,
            "1.0888869450418352160768E+28",
            "1.0888869450418352160768E+28",
            True,
        ),
        _Row("1E+2", 10, "9.332621544E+155", "9.332621545E+155", False),
        _Row(
            "1.000000000000000000000000000000000000000000000000000000000001",
            28,
            "0.9999999999999999999999999999",
            "1",
            True,
        ),
        _Row(
            "0.999999999999999999999999999999999999999999999999999999999999",
            28,
            "1",
            "1.000000000000000000000000001",
            False,
        ),
        _Row(
            "4.000000000000000000000000000000000000000000000000000000000001",
            28,
            "6",
            "6.000000000000000000000000001",
            False,
        ),
        _Row(
            "3.999999999999999999999999999999999999999999999999999999999999",
            28,
            "5.999999999999999999999999999",
            "6",
            True,
        ),
        _Row("1E-60", 28, "9.999999999999999999999999999E+59", "1E+60", True),
        _Row(
            "-1E-60", 28, "-1E+60", "-1.000000000000000000000000001E+60", False
        ),
        _Row(
            "3E-60",
            28,
            "3.333333333333333333333333333E+59",
            "3.333333333333333333333333334E+59",
            False,
        ),
        _Row(
            "-0.999999999999999999999999999999999999999999999999999999999999",
            28,
            "-1E+60",
            "-1.000000000000000000000000001E+60",
            False,
        ),
        _Row(
            "-1.000000000000000000000000000000000000000000000000000000000008",
            28,
            "1.249999999999999999999999999E+59",
            "1.25E+59",
            True,
        ),
        _Row(
            "-1.999999999999999999999999999999999999999999999999999999999999",
            28,
            "5E+59",
            "5.000000000000000000000000001E+59",
            False,
        ),
        _Row(
            "-3.000000000000000000000000000000000000000000000000000000000001",
            28,
            "1.666666666666666666666666666E+59",
            "1.666666666666666666666666667E+59",
            True,
        ),
    ]
    for row in rows:
        for mode in _modes():
            testing.assert_true(
                BigDecimal(row.x).gamma(row.precision, mode)
                == row.expected(mode),
                "gamma(" + row.x + ") under " + String(mode),
            )


def test_lgamma_against_the_table() raises:
    """Test every mode against mpmath, next to zeros of lgamma too."""
    var rows: List[_Row] = [
        _Row(
            "0.5",
            28,
            "0.5723649429247000870717136756",
            "0.5723649429247000870717136757",
            True,
        ),
        _Row(
            "1.5",
            28,
            "-0.1207822376352452223455184457",
            "-0.1207822376352452223455184458",
            True,
        ),
        _Row(
            "-1.5",
            40,
            "0.8600470153764810145109326816703567873271",
            "0.8600470153764810145109326816703567873272",
            True,
        ),
        _Row(
            "1E+10",
            28,
            "220258509288.8105814700419231",
            "220258509288.8105814700419232",
            False,
        ),
        _Row(
            "1E+100",
            28,
            "2.292585092994045684017991454E+102",
            "2.292585092994045684017991455E+102",
            True,
        ),
        _Row(
            "1E-60",
            28,
            "138.1551055796427410410794872",
            "138.1551055796427410410794873",
            True,
        ),
        _Row(
            "1.00000000000000000001",
            28,
            "-5.772156649015328605982874197E-21",
            "-5.772156649015328605982874198E-21",
            False,
        ),
        _Row(
            "1.000000000000000000000000000000000000000000000000000000000001",
            28,
            "-5.7721566490153286060651209E-61",
            "-5.772156649015328606065120901E-61",
            True,
        ),
        _Row(
            "1.999999999999999999999999999999999999999999999999999999999999",
            28,
            "-4.227843350984671393934879099E-61",
            "-4.2278433509846713939348791E-61",
            False,
        ),
        _Row(
            "-0.999999999999999999999999999999999999999999999999999999999999",
            28,
            "138.1551055796427410410794872",
            "138.1551055796427410410794873",
            True,
        ),
        _Row(
            "-2.4570247382208006230394541476511795432366",
            28,
            "-3.169075606028381801839358415E-42",
            "-3.169075606028381801839358416E-42",
            False,
        ),
        _Row(
            "-12345678901234567890.0000000000000000000000000000000000000000000000000000000000003",
            28,
            "-530368362994617042049.8447413",
            "-530368362994617042049.8447414",
            False,
        ),
    ]
    for row in rows:
        for mode in _modes():
            testing.assert_true(
                BigDecimal(row.x).lgamma(row.precision, mode)
                == row.expected(mode),
                "lgamma(" + row.x + ") under " + String(mode),
            )


def test_digamma_against_the_table() raises:
    """Test every mode against mpmath."""
    var rows: List[_Row] = [
        _Row(
            "0.5",
            28,
            "-1.963510026021423479440976332",
            "-1.963510026021423479440976333",
            True,
        ),
        _Row(
            "-1.5",
            40,
            "0.7031566406452431872256903336679110994735",
            "0.7031566406452431872256903336679110994736",
            False,
        ),
        _Row(
            "1",
            28,
            "-0.5772156649015328606065120900",
            "-0.5772156649015328606065120901",
            True,
        ),
        _Row(
            "100.5",
            28,
            "4.605174352581845211868678785",
            "4.605174352581845211868678786",
            True,
        ),
        _Row(
            "0.001",
            12,
            "-1000.57557193",
            "-1000.57557194",
            False,
        ),
        _Row(
            "1.461632144968362341262659542325721328468",
            28,
            "-1.898611714837602976558325268E-40",
            "-1.898611714837602976558325269E-40",
            True,
        ),
        _Row(
            "-0.504083008264455409258269304533302498955",
            28,
            "3.443452783502240665525515093E-39",
            "3.443452783502240665525515094E-39",
            False,
        ),
        _Row(
            "1E-60",
            28,
            "-1.000000000000000000000000000E+60",
            "-1.000000000000000000000000001E+60",
            False,
        ),
        _Row(
            "-1E-60",
            28,
            "9.999999999999999999999999999E+59",
            "1.000000000000000000000000000E+60",
            True,
        ),
        _Row(
            "3E-60",
            28,
            "-3.333333333333333333333333333E+59",
            "-3.333333333333333333333333334E+59",
            False,
        ),
        _Row(
            "-1.99999999999999999999999999999999999999999999999999",
            28,
            "-9.999999999999999999999999999E+49",
            "-1.000000000000000000000000000E+50",
            True,
        ),
        _Row(
            "-3.0000000000000000000000000000000000000004",
            9,
            "2.50000000E+39",
            "2.50000001E+39",
            False,
        ),
        _Row(
            "-100000000000000000000000000000000000000000000000000.5",
            28,
            "115.1292546497022842008995727",
            "115.1292546497022842008995728",
            False,
        ),
        _Row(
            "-1000000000000000000000000000000.00000000000000000001",
            9,
            "1.00000000E+20",
            "1.00000001E+20",
            False,
        ),
        _Row(
            "1E+300",
            28,
            "690.7755278982137052053974364",
            "690.7755278982137052053974365",
            False,
        ),
        _Row(
            "-100000000000000000000000000000000000000000000000006.9",
            2,
            "1.0E+2",
            "1.1E+2",
            True,
        ),
        _Row(
            "-1.0000000000000000000000000000000000000000000000000000000000003",
            28,
            "3.333333333333333333333333333E+60",
            "3.333333333333333333333333334E+60",
            False,
        ),
        _Row(
            "-0.99999999999999999999",
            28,
            "-99999999999999999999.57721566",
            "-99999999999999999999.57721567",
            False,
        ),
        _Row(
            "-0.99999999999999999999999999999999999999997",
            28,
            "-3.333333333333333333333333333E+40",
            "-3.333333333333333333333333334E+40",
            False,
        ),
    ]
    for row in rows:
        for mode in _modes():
            testing.assert_equal(
                String(BigDecimal(row.x).digamma(row.precision, mode)),
                String(row.expected(mode)),
                "digamma of " + row.x + " under " + String(mode),
            )


def test_erf_against_the_table() raises:
    """Test every mode against mpmath."""
    var rows: List[_Row] = [
        _Row(
            "0.5",
            28,
            "0.5204998778130465376827466538",
            "0.5204998778130465376827466539",
            True,
        ),
        _Row(
            "-1.25",
            40,
            "-0.9229001282564582301365234811972811404236",
            "-0.9229001282564582301365234811972811404237",
            False,
        ),
        _Row(
            "2",
            28,
            "0.9953222650189527341620692563",
            "0.9953222650189527341620692564",
            True,
        ),
        _Row(
            "6.2",
            28,
            "0.9999999999999999981833243827",
            "0.9999999999999999981833243828",
            True,
        ),
        _Row(
            "8",
            28,
            "0.9999999999999999999999999999",
            "1.000000000000000000000000000",
            True,
        ),
        _Row(
            "-8",
            28,
            "-0.9999999999999999999999999999",
            "-1.000000000000000000000000000",
            True,
        ),
        _Row(
            "1E-60",
            28,
            "1.128379167095512573896158903E-60",
            "1.128379167095512573896158904E-60",
            False,
        ),
        _Row("1000", 9, "0.999999999", "1.00000000", True),
        _Row(
            "3.5",
            5,
            "0.99999",
            "1.0000",
            True,
        ),
        _Row(
            "0.0001",
            16,
            "0.0001128379163334248",
            "0.0001128379163334249",
            True,
        ),
    ]
    for row in rows:
        for mode in _modes():
            testing.assert_equal(
                String(BigDecimal(row.x).erf(row.precision, mode)),
                String(row.expected(mode)),
                "erf of " + row.x + " under " + String(mode),
            )


def test_erfc_against_the_table() raises:
    """Test every mode against mpmath."""
    var rows: List[_Row] = [
        _Row(
            "0.5",
            28,
            "0.4795001221869534623172533461",
            "0.4795001221869534623172533462",
            False,
        ),
        _Row(
            "-1.25",
            40,
            "1.922900128256458230136523481197281140423",
            "1.922900128256458230136523481197281140424",
            True,
        ),
        _Row(
            "2",
            28,
            "0.004677734981047265837930743632",
            "0.004677734981047265837930743633",
            True,
        ),
        _Row(
            "6.2",
            28,
            "1.816675617238131072378240345E-18",
            "1.816675617238131072378240346E-18",
            True,
        ),
        _Row(
            "8",
            28,
            "1.122429717298292707996788844E-29",
            "1.122429717298292707996788845E-29",
            False,
        ),
        _Row(
            "-8",
            28,
            "1.999999999999999999999999999",
            "2.000000000000000000000000000",
            True,
        ),
        _Row(
            "1E-60",
            28,
            "0.9999999999999999999999999999",
            "1.000000000000000000000000000",
            True,
        ),
        _Row(
            "-1E-60",
            28,
            "1.000000000000000000000000000",
            "1.000000000000000000000000001",
            False,
        ),
        _Row(
            "3.5",
            5,
            "7.4309E-7",
            "7.4310E-7",
            True,
        ),
        _Row(
            "20.25",
            28,
            "2.272956417880783670852495026E-180",
            "2.272956417880783670852495027E-180",
            False,
        ),
        _Row(
            "40",
            60,
            "1.89696105996627650926827825971341543493690756392918618346283E-697",
            "1.89696105996627650926827825971341543493690756392918618346284E-697",
            False,
        ),
        _Row(
            "1E-28",
            28,
            "0.9999999999999999999999999998",
            "0.9999999999999999999999999999",
            True,
        ),
    ]
    for row in rows:
        for mode in _modes():
            testing.assert_equal(
                String(BigDecimal(row.x).erfc(row.precision, mode)),
                String(row.expected(mode)),
                "erfc of " + row.x + " under " + String(mode),
            )


def test_beta_against_the_table() raises:
    """Test every mode against mpmath and exact fractions, both ways round."""
    var rows: List[_Pair] = [
        _Pair("1", "0.9999999", 1, "1", "2", False),
        _Pair(
            "2",
            "3",
            28,
            "8333333333333333333333333333E-29",
            "8333333333333333333333333334E-29",
            False,
        ),
        _Pair("1", "8", 28, "125E-3", "125E-3", False),
        _Pair(
            "0.5",
            "0.5",
            28,
            "3141592653589793238462643383E-27",
            "3141592653589793238462643384E-27",
            False,
        ),
        _Pair("-0.5", "2", 9, "-4E0", "-4E0", False),
        _Pair(
            "-1.5",
            "-2.25",
            28,
            "-1537613301244009999547900531E-26",
            "-1537613301244009999547900532E-26",
            True,
        ),
        _Pair(
            "-7.3",
            "2.5",
            40,
            "-8909803724929758209549387285281781056125E-42",
            "-8909803724929758209549387285281781056126E-42",
            True,
        ),
        _Pair(
            "-3",
            "2",
            28,
            "1666666666666666666666666666E-28",
            "1666666666666666666666666667E-28",
            True,
        ),
        _Pair(
            "0.1",
            "0.2",
            28,
            "1459937149276482994287309662E-26",
            "1459937149276482994287309663E-26",
            True,
        ),
        _Pair(
            "1E+30",
            "2.5",
            28,
            "1329340388179137020473625612E-102",
            "1329340388179137020473625613E-102",
            True,
        ),
        _Pair(
            "-1234567890123456.5",
            "0.25",
            28,
            "4325012160636292370749992851E-31",
            "4325012160636292370749992852E-31",
            False,
        ),
        _Pair(
            "1.000000000000000000000000000000000000000000000000000000000001",
            "0.25",
            28,
            "3999999999999999999999999999E-27",
            "4E0",
            True,
        ),
        _Pair(
            "1.000000000000000000000000000000000000000000000000000000000001",
            "-0.25",
            9,
            "-4E0",
            "-400000001E-8",
            False,
        ),
        _Pair(
            "4.000000000000000000000000000000000000000000000000000000000001",
            "5",
            28,
            "3571428571428571428571428571E-30",
            "3571428571428571428571428572E-30",
            False,
        ),
        _Pair(
            "2.000000000000000000000000000000000000000000000000000000000001",
            "4",
            28,
            "4999999999999999999999999999E-29",
            "5E-2",
            True,
        ),
        _Pair(
            "2.000000000000000000000000000000000000000000000000000000000001",
            "-0.5",
            28,
            "-4E0",
            "-4000000000000000000000000001E-27",
            False,
        ),
        _Pair(
            "1E-60", "2.5", 28, "9999999999999999999999999999E32", "1E60", True
        ),
        _Pair(
            "-1.000000000000000000000000000000000000000000000000000000000001",
            "1.25",
            28,
            "2499999999999999999999999999E32",
            "25E58",
            True,
        ),
        _Pair(
            "-2.000000000000000000000000000000000000000000000000000000000001",
            "0.5",
            28,
            "-3749999999999999999999999999E32",
            "-375E57",
            True,
        ),
        _Pair(
            "1E-90",
            "1E-90",
            28,
            "1999999999999999999999999999E63",
            "2E90",
            True,
        ),
        _Pair(
            "1E-90",
            "-5E-91",
            28,
            "-1E90",
            "-1000000000000000000000000001E63",
            False,
        ),
        _Pair(
            "-1E-90",
            "-1E-90",
            28,
            "-1999999999999999999999999999E63",
            "-2E90",
            True,
        ),
        _Pair(
            "1.000000000000000000000000000000000000000000000000000000000000000000000000000000000000000001",
            "0.999999999999999999999999999999999999999999999999999999999999999999999999999999999999999999",
            28,
            "1E0",
            "1000000000000000000000000001E-27",
            False,
        ),
        _Pair(
            "-2.000000000000000000000000000000000000000000000000000000000000000000000000000000000000000002",
            "0.999999999999999999999999999999999999999999999999999999999999999999999999999999999999999999",
            28,
            "-7499999999999999999999999999E-28",
            "-75E-2",
            True,
        ),
        _Pair(
            "1E-90",
            "1E-20",
            28,
            "1E90",
            "1000000000000000000000000001E63",
            False,
        ),
        _Pair(
            "2",
            "1E+200",
            28,
            "9999999999999999999999999999E-428",
            "1E-400",
            True,
        ),
        _Pair(
            "4",
            "1E+200",
            28,
            "5999999999999999999999999999E-827",
            "6E-800",
            True,
        ),
        _Pair(
            "1E-60",
            "1E+30",
            28,
            "9999999999999999999999999999E32",
            "1E60",
            True,
        ),
        _Pair(
            "1E-60",
            "4E+40",
            28,
            "9999999999999999999999999999E32",
            "1E60",
            True,
        ),
        _Pair(
            "3E-1390000000000000000",
            "1E-1390000000000000000",
            9,
            "1.33333333E+1390000000000000000",
            "1.33333334E+1390000000000000000",
            False,
        ),
        _Pair(
            "1E+1900000000000000000",
            "-0.5",
            9,
            "-3.54490770E+950000000000000000",
            "-3.54490771E+950000000000000000",
            False,
        ),
        _Pair(
            "1",
            "4E+2305843009213693945",
            28,
            "2.5E-2305843009213693946",
            "2.5E-2305843009213693946",
            False,
        ),
        _Pair(
            "1",
            "3E+2305843009213693945",
            6,
            "3.33333E-2305843009213693946",
            "3.33334E-2305843009213693946",
            False,
        ),
        _Pair("1", "1E+400000", 28, "1E-400000", "1E-400000", False),
        _Pair("1", "-4E+400000", 28, "-2.5E-400001", "-2.5E-400001", False),
        _Pair("2", "1E+400000", 5, "9.9999E-800001", "1E-800000", True),
        _Pair(
            "1E-218",
            "1E-417",
            200,
            "1E+417",
            "1.0000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000001E+417",
            True,
        ),
        _Pair(
            "2E-219",
            "1E-418",
            200,
            "1E+418",
            "1.0000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000001E+418",
            False,
        ),
        _Pair(
            "3E-140",
            "1E-645",
            110,
            "1E+645",
            "1.0000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000001E+645",
            False,
        ),
        _Pair(
            "-3.000000000000000000000000000000000000000000000000000000000001",
            "90.000000000000000000000000000000000000000000000000000000000001",
            28,
            "113564E60",
            "1135640000000000000000000001E38",
            False,
        ),
        _Pair(
            "-1.000000000000000000000000000000000000000000000000000000000001",
            "4.000000000000000000000000000000000000000000000000000000000001",
            28,
            "3E60",
            "3000000000000000000000000001E33",
            False,
        ),
        _Pair(
            "-2.000000000000000000000000000000000000000000000000000000000001",
            "5.000000000000000000000000000000000000000000000000000000000003",
            9,
            "-6E60",
            "-600000001E52",
            False,
        ),
        _Pair(
            "-2.999999999999999999999999999999",
            "-2.9999999999999999999999999999999999999999999999999999999999996",
            9,
            "499999999E53",
            "5E61",
            True,
        ),
    ]
    for row in rows:
        var a = BigDecimal(row.a)
        var b = BigDecimal(row.b)
        var expected = _Row(
            row.a,
            row.precision,
            row.toward_zero,
            row.away,
            row.nearest_is_away,
        )
        for mode in _modes():
            for value in [
                a.beta(row.precision, mode, other=b),
                b.beta(row.precision, mode, other=a),
            ]:
                testing.assert_true(
                    value == expected.expected(mode),
                    "beta("
                    + row.a
                    + ", "
                    + row.b
                    + ") under "
                    + String(mode)
                    + " gave "
                    + String(value),
                )


def test_beta_special_values() raises:
    """Test zero, poles, exact results and the ends of the range."""
    var half = BigDecimal("0.5")
    testing.assert_equal(
        String(BigDecimal(1).beta(other=BigDecimal(4))), "0.25"
    )
    testing.assert_equal(
        String(BigDecimal("0.1").beta(other=BigDecimal(1))), "1E+1"
    )
    testing.assert_equal(String(half.beta(other=BigDecimal("-2.5"))), "0")
    testing.assert_equal(
        String(BigDecimal(-2).beta(other=BigDecimal(1))), "-0.5"
    )
    for text in ["0 1", "0 0", "-2 0.5", "-2 3", "-2 -2", "-1E+30 0.5"]:
        var parts = text.split(" ")
        with testing.assert_raises(contains="ValueError"):
            _ = BigDecimal(String(parts[0])).beta(
                other=BigDecimal(String(parts[1]))
            )
    var tiny = BigDecimal("1E-2000000000000000000")
    testing.assert_equal(
        String(tiny.beta(4, RoundingMode.ROUND_DOWN, other=tiny)),
        "1.999E+2000000000000000000",
    )
    var huge = BigDecimal("1E+2000000000000000000")
    testing.assert_true(huge.beta(other=tiny) == huge)
    testing.assert_true(huge.beta(other=BigDecimal(1)) == tiny)
    for other in ["2", "1.5", "1E+30"]:
        with testing.assert_raises(contains="OverflowError"):
            _ = huge.beta(other=BigDecimal(other))


def test_zeta_against_the_table() raises:
    """Test every mode against mpmath."""
    var rows: List[_Row] = [
        _Row(
            "2",
            28,
            "1644934066848226436472415166E-27",
            "1644934066848226436472415167E-27",
            True,
        ),
        _Row(
            "3",
            40,
            "1202056903159594285399738161511449990764E-39",
            "1202056903159594285399738161511449990765E-39",
            True,
        ),
        _Row(
            "0.5",
            28,
            "-1460354508809586812889499152E-27",
            "-1460354508809586812889499153E-27",
            True,
        ),
        _Row(
            "1.5",
            28,
            "2612375348685488343348567567E-27",
            "2612375348685488343348567568E-27",
            True,
        ),
        _Row(
            "-1",
            28,
            "-8333333333333333333333333333E-29",
            "-8333333333333333333333333334E-29",
            False,
        ),
        _Row(
            "-0.5",
            28,
            "-2078862249773545660173067253E-28",
            "-2078862249773545660173067254E-28",
            True,
        ),
        _Row(
            "-7.3",
            28,
            "3936040865716960583379905547E-30",
            "3936040865716960583379905548E-30",
            False,
        ),
        _Row(
            "-1000.5",
            28,
            "-7554119756510561687363742075E1742",
            "-7554119756510561687363742076E1742",
            False,
        ),
        _Row(
            "28",
            28,
            "1000000003725334024788457054E-27",
            "1000000003725334024788457055E-27",
            True,
        ),
        _Row("93", 28, "1E0", "1000000000000000000000000001E-27", False),
        _Row("94", 28, "1E0", "1000000000000000000000000001E-27", False),
        _Row(
            "88",
            28,
            "1000000000000000000000000003E-27",
            "1000000000000000000000000004E-27",
            False,
        ),
        _Row("100", 28, "1E0", "1000000000000000000000000001E-27", False),
        _Row("1E-60", 28, "-5E-1", "-5000000000000000000000000001E-28", False),
        _Row("-1E-60", 28, "-4999999999999999999999999999E-28", "-5E-1", True),
        _Row(
            "1.000000000000000000000000000000000000000000000000000000000001",
            28,
            "1E60",
            "1000000000000000000000000001E33",
            False,
        ),
        _Row(
            "0.999999999999999999999999999999999999999999999999999999999999",
            28,
            "-9999999999999999999999999999E32",
            "-1E60",
            True,
        ),
        _Row(
            "1.000000000000000000000000000000000000000000000000000000000004",
            28,
            "25E58",
            "2500000000000000000000000001E32",
            False,
        ),
        _Row(
            "1.000000000000000000000000000000000000000000000000000000000003",
            28,
            "3333333333333333333333333333E32",
            "3333333333333333333333333334E32",
            False,
        ),
        _Row("1.00001", 9, "100000577E-3", "100000578E-3", False),
        _Row(
            "-2.000000000000000000000000000000000000000000000000000000000001",
            28,
            "3044845705839327078025153047E-89",
            "3044845705839327078025153048E-89",
            False,
        ),
        _Row(
            "-3.999999999999999999999999999999999999999999999999999999999999",
            28,
            "7983811450268624280696670798E-90",
            "7983811450268624280696670799E-90",
            True,
        ),
        _Row("7", 1, "1E0", "2E0", False),
        _Row("0.99", 1, "-9E1", "-1E2", True),
    ]
    for row in rows:
        for mode in _modes():
            var value = BigDecimal(row.x).zeta(row.precision, mode)
            testing.assert_true(
                value == row.expected(mode),
                "zeta("
                + row.x
                + ") under "
                + String(mode)
                + " gave "
                + String(value),
            )


def test_zeta_special_values() raises:
    """Test zero, the pole, the zeros and the ends of the range."""
    testing.assert_equal(String(BigDecimal(0).zeta()), "-0.5")
    for text in ["-2", "-100", "-2E+30", "-1E+2000000000000000000"]:
        testing.assert_equal(String(BigDecimal(text).zeta()), "0")
    with testing.assert_raises(contains="ValueError"):
        _ = BigDecimal("1.00").zeta()
    var up = RoundingMode.ROUND_UP
    testing.assert_equal(
        String(BigDecimal("1E+2000000000000000000").zeta(5, up)), "1.0001"
    )
    testing.assert_equal(String(BigDecimal(1000000).zeta(5, up)), "1.0001")
    # The last odd integer that fits.
    var last = BigDecimal("-144764920314121409")
    testing.assert_equal(
        String(last.zeta()),
        "-4.029410290941836160739698672E+2305843009213693975",
    )
    with testing.assert_raises(contains="OverflowError"):
        _ = (last - BigDecimal(2)).zeta()
    # These raised, because too few terms were taken.
    for item in [(184, 230), (227, 300), (543, 1000)]:
        var x = BigDecimal(item[0])
        testing.assert_true(
            x.zeta(item[1]) == x.zeta(item[1] + 200).round_to_precision(item[1])
        )
    # The conversion to binary never came back from this one.
    testing.assert_true(
        BigDecimal("0." + "9" * 40 + "4" + "9" * 479).zeta()
        == BigDecimal("-2E+40")
    )
    # Next to the pole, with far more digits than the result.
    testing.assert_equal(
        String(BigDecimal("1." + "0" * 49999 + "1").zeta(5, up)),
        "1.0001E+50000",
    )
    testing.assert_equal(
        String(BigDecimal("1E-2000000000000000000").zeta(5, up)), "-0.50001"
    )
    for text in ["-160000000000000000.5", "-1000000000000000000000000000000.5"]:
        with testing.assert_raises(contains="OverflowError"):
            _ = BigDecimal(text).zeta()


def test_lgamma_far_below_zero() raises:
    """Test a negative argument with more digits than the precision."""
    var x = BigDecimal("-100000000000000000000000000000000000000000000000000.5")
    testing.assert_equal(String(x.lgamma(2)), "-1.1E+52")
    testing.assert_equal(
        String(x.lgamma(60)),
        "-11412925464970228420089957273421821038005507443143979.7836299",
    )


def test_long_arguments_next_to_a_zero() raises:
    """Test few digits of a result that is as small as the argument is long."""
    for start in ["1.4616321449683623", "-2.4570247382208006"]:
        var log = start.startswith("-")
        # The secant method, until the value is below `2^-8700`.
        var a = BigFloat(start, 8800)
        var b = a + BigFloat("1e-16", 8800)
        var at_a = a.lgamma() if log else a.digamma()
        var at_b = b.lgamma() if log else b.digamma()
        while at_b.logb() > BigInt(-8700):
            var next = b - at_b * (b - a) / (at_b - at_a)
            a = b.copy()
            at_a = at_b.copy()
            b = next.copy()
            at_b = b.lgamma() if log else b.digamma()
        var x = b.to_bigdecimal_rounded(2600)
        for precision in [1, 5]:
            var few = x.lgamma(precision) if log else x.digamma(precision)
            var more = x.lgamma(30) if log else x.digamma(30)
            testing.assert_true(more.adjusted() < -2590)
            testing.assert_true(
                few == more.round_to_precision(precision),
                "next to the zero at " + start,
            )


def test_erf_out_of_range() raises:
    """Test zero, and results next to a limit or past the exponent range."""
    testing.assert_equal(String(BigDecimal(0).erf()), "0")
    testing.assert_equal(String(BigDecimal(0).erfc()), "1")
    var huge = BigDecimal("1E+2000000000000000000")
    testing.assert_true(huge.erf() == BigDecimal(1))
    testing.assert_equal(
        String(huge.erf(5, RoundingMode.ROUND_DOWN)), "0.99999"
    )
    testing.assert_true((-huge).erfc() == BigDecimal(2))
    testing.assert_equal(
        String((-huge).erfc(5, RoundingMode.ROUND_FLOOR)), "1.9999"
    )
    testing.assert_equal(
        String(BigDecimal("2.3E+9").erfc(5)), "1.3038E-2297417809268202178"
    )
    for text in ["2.305E+9", "2.6E+9", "1E+2000000000000000000"]:
        with testing.assert_raises(contains="too small"):
            _ = BigDecimal(text).erfc()


def test_digamma_at_the_ends_of_the_range() raises:
    """Test the largest and the smallest exponents."""
    testing.assert_equal(
        String(BigDecimal("1E+2305843009213693951").digamma()),
        "5309399739799983625.155108668",
    )
    testing.assert_equal(
        String(BigDecimal("3E-2305843009213693951").digamma(5)),
        "-3.3333E+2305843009213693950",
    )


def test_gamma_of_an_integer() raises:
    """Test that gamma(n) is (n - 1)!, exact where it fits."""
    for n in range(1, 80):
        var factorial = BigDecimal(n - 1).factorial()
        testing.assert_true(BigDecimal(n).gamma(120) == factorial)
        for mode in _modes():
            for precision in [1, 5, 28]:
                var expected = factorial.copy()
                expected.round_to_precision_inplace(
                    precision, mode, True, False
                )
                testing.assert_true(
                    BigDecimal(n).gamma(precision, mode) == expected,
                    "gamma(" + String(n) + ")",
                )
    testing.assert_equal(String(BigDecimal("5.00").gamma()), "24")
    testing.assert_equal(String(BigDecimal(1).lgamma()), "0")
    testing.assert_equal(String(BigDecimal("2.0").lgamma()), "0")


def test_gamma_at_a_pole_raises() raises:
    """Test zero and the negative integers."""
    for text in ["0", "-0.0", "-1", "-7.00", "-1E+30"]:
        with testing.assert_raises(contains="ValueError"):
            _ = BigDecimal(text).gamma()
        with testing.assert_raises(contains="ValueError"):
            _ = BigDecimal(text).lgamma()
        with testing.assert_raises(contains="ValueError"):
            _ = BigDecimal(text).digamma()


def test_gamma_out_of_range_raises() raises:
    """Test the results that are too large and too small."""
    # The largest exponent is about 2.3059E+18.
    testing.assert_equal(
        String(BigDecimal("1.38E+17").gamma(5)), "1.5250E+2305370675420721878"
    )
    for text in ["1.39E+17", "1.6E+17", "1E+1000000000000000000"]:
        with testing.assert_raises(contains="too large"):
            _ = BigDecimal(text).gamma()
    for text in ["-139000000000000000.5", "-1000000000000000000000.5"]:
        with testing.assert_raises(contains="too small"):
            _ = BigDecimal(text).gamma()


def test_int_of_a_decimal() raises:
    """Test that Int() takes any value whose whole part fits."""
    testing.assert_equal(Int(BigDecimal("1.5")), 1)
    testing.assert_equal(Int(BigDecimal("-1.9")), -1)
    testing.assert_equal(Int(BigDecimal("5.00")), 5)
    testing.assert_equal(Int(BigDecimal("1E+3")), 1000)
    testing.assert_equal(Int(BigDecimal("1E-400")), 0)
    testing.assert_equal(Int(BigDecimal("0E+30")), 0)
    testing.assert_equal(Int(BigDecimal("9223372036854775807.9")), Int.max)
    testing.assert_equal(Int(BigDecimal("-9223372036854775808")), Int.min)
    for text in ["9223372036854775808", "1E+2000000000000000000"]:
        with testing.assert_raises():
            _ = Int(BigDecimal(text))
    # The factorial converts its argument this way.
    testing.assert_equal(String(BigDecimal("1E+1").factorial()), "3628800")


def main() raises:
    testing.TestSuite.discover_tests[__functions_in_module()]().run()
