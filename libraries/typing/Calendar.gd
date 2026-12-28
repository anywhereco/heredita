extends Resource
class_name Calendar

const MPY_TO_SPS = 525600.0  # aka just "How many minutes are in a year"
const SPS_TO_MPY = 1 / MPY_TO_SPS

const YEARS_IN_CYCLE = 400
const DAYS_IN_CYCLE = 146097  # 303 non leap years and 97 leap years

const MIN_MPY = 0.0005

enum Month {
	JANUARY,
	FEBRUARY,
	MARCH,
	APRIL,
	MAY,
	JUNE,
	JULY,
	AUGUST,
	SEPTEMBER,
	OCTOBER,
	NOVEMBER,
	DECEMBER,
	MAXIMUM
}

var minutes_per_year: float
var factor: float:
	get():
		return MPY_TO_SPS / minutes_per_year

var year: int
var month: Month
var day: int

var hour: int
var minute: int
var second: float

var paused: bool

var last_process_time: float
var update_from_lpt: bool

func _init(mpy: float, _year: int) -> void:
	minutes_per_year = maxf(mpy, MIN_MPY)
	year = _year
	month = Month.JANUARY
	day = 1
	hour = 0
	minute = 0
	second = 0
	paused = false

	last_process_time = Time.get_unix_time_from_system()
	update_from_lpt = false


## Same as the regular function, but in the case of failure returns null
static func from_json_safe(json: Dictionary) -> Calendar:
	for key: String in ["minutes_per_year", "year", "month", "day", "hour", "minute", "second", "paused"]:
		if not json.has(key):
			return null
	if (
		typeof(json["minutes_per_year"]) != TYPE_FLOAT
		or not is_finite(float(json["minutes_per_year"]))
		or typeof(json["year"]) not in [TYPE_FLOAT, TYPE_INT]
		or not is_finite(float(json["year"]))
		or typeof(json["month"]) not in [TYPE_FLOAT, TYPE_INT]
		or not is_finite(float(json["month"]))
		or typeof(json["day"]) not in [TYPE_FLOAT, TYPE_INT]
		or not is_finite(float(json["day"]))
		or typeof(json["hour"]) not in [TYPE_FLOAT, TYPE_INT]
		or not is_finite(float(json["hour"]))
		or typeof(json["minute"]) not in [TYPE_FLOAT, TYPE_INT]
		or not is_finite(float(json["minute"]))
		or typeof(json["second"]) != TYPE_FLOAT
		or not is_finite(float(json["second"]))
		or (
			json.has("last_process_time")
			and (
				typeof(json["last_process_time"]) != TYPE_FLOAT
				or not is_finite(float(json["last_process_time"]))
			)
		)
		or typeof(json["paused"]) != TYPE_BOOL
		or (json.has("update_from_lpt") and typeof(json["update_from_lpt"]) != TYPE_BOOL)
	):
		return null
	var y := int(json["year"])
	var m := int(json["month"])
	var d := int(json["day"])
	var h := int(json["hour"])
	var min_v := int(json["minute"])
	var sec := float(json["second"])
	if (
		absf(float(json["year"])) > 1_000_000_000.0
		or float(json["month"]) != float(m)
		or m < 0
		or m >= Month.MAXIMUM
		or d < 1
		or d > days_in_month_static(m as Month, y)
		or h < 0
		or h > 23
		or min_v < 0
		or min_v > 59
		or sec < 0.0
		or sec >= 60.0
		or (json.has("last_process_time") and absf(float(json["last_process_time"])) > 1e12)
	):
		return null
	return from_json(json)


static func from_json(json: Dictionary) -> Calendar:
	var inst := new(0, 0)
	@warning_ignore("unsafe_call_argument")
	inst.minutes_per_year = maxf(json["minutes_per_year"], MIN_MPY)
	inst.year = json["year"]
	inst.month = json["month"]
	inst.day = json["day"]
	inst.hour = json["hour"]
	inst.minute = json["minute"]
	inst.second = json["second"]
	inst.paused = json["paused"]
	if json.has("last_process_time") and json.has("update_from_lpt"):
		inst.last_process_time = json["last_process_time"]
		inst.update_from_lpt = json["update_from_lpt"]
	else:
		inst.last_process_time = Time.get_unix_time_from_system()
		inst.update_from_lpt = false
	return inst


@warning_ignore("shadowed_variable")
static func is_leap_year(year: int) -> bool:
	return (year % 4 == 0) and ((year % 100 != 0) or (year % 400 == 0))


static func get_ordinal(number: int) -> String:
	var last_digit: int = number % 10
	var last_pair: int = number % 100
	var ordinal_key := "other"

	if last_digit == 1 and last_pair != 11:
		ordinal_key = "first"
	elif last_digit == 2 and last_pair != 12:
		ordinal_key = "second"
	elif last_digit == 3 and last_pair != 13:
		ordinal_key = "third"
	return TranslationServer.translate("calendar/ordinal." + ordinal_key) % number


@warning_ignore("shadowed_variable")
static func month_string(month: Month) -> String:
	@warning_ignore("unsafe_call_argument")
	return TranslationServer.translate("calendar/month." + Month.keys()[month].to_lower())


@warning_ignore("shadowed_variable")
static func days_in_month_static(month: Month, year: int) -> int:
	match month:
		Month.JANUARY:
			return 31
		Month.FEBRUARY:
			return 29 if is_leap_year(year) else 28
		Month.MARCH:
			return 31
		Month.APRIL:
			return 30
		Month.MAY:
			return 31
		Month.JUNE:
			return 30
		Month.JULY:
			return 31
		Month.AUGUST:
			return 31
		Month.SEPTEMBER:
			return 30
		Month.OCTOBER:
			return 31
		Month.NOVEMBER:
			return 30
		Month.DECEMBER:
			return 31
		_:
			push_error("month %d doesn't have a set amount of days waaaa" % month)
			return 0


## Returns Month.MAXIMUM if no valid month could be determined
static func str_to_month(string: String) -> Month:
	@warning_ignore("shadowed_variable")
	for month: int in range(Month.MAXIMUM):
		if string.to_lower() == month_string(month as Month).to_lower():
			return month as Month

	match string.to_lower():
		"jan", "january":
			return Month.JANUARY
		"feb", "febuary", "february":  # epic anti-tpyo prevention
			return Month.FEBRUARY
		"mar", "march":
			return Month.MARCH
		"apr", "april":
			return Month.APRIL
		"may":
			return Month.MAY
		"jun", "june":
			return Month.JUNE
		"jul", "july":
			return Month.JULY
		"aug", "august":
			return Month.AUGUST
		"sep", "september":
			return Month.SEPTEMBER
		"oct", "october":
			return Month.OCTOBER
		"nov", "november":
			return Month.NOVEMBER
		"dec", "december":
			return Month.DECEMBER
		_:
			return Month.MAXIMUM


func days_in_month() -> int:
	return days_in_month_static(month, year)


func process(delta: float) -> void:
	if update_from_lpt:
		update_from_lpt = false
		var elapsed := maxf(0.0, Time.get_unix_time_from_system() - last_process_time)
		process(elapsed)
		last_process_time = Time.get_unix_time_from_system()
		return

	last_process_time = Time.get_unix_time_from_system()

	if paused:
		return

	second += delta * factor

	minute += int(floor(second / 60.0))
	second = fposmod(second, 60.0)
	if second >= 60.0:
		second = 0.0
		minute += 1

	hour += int(floor(minute / 60.0))
	minute = posmod(minute, 60)

	day += int(floor(hour / 24.0))
	hour = posmod(hour, 24)

	if day <= 1 - DAYS_IN_CYCLE and (year < 0 or year - YEARS_IN_CYCLE >= 1):
		@warning_ignore("integer_division")
		var back_cycles: int = (1 - day) / DAYS_IN_CYCLE
		if year > 0:
			@warning_ignore("integer_division")
			back_cycles = mini(back_cycles, (year - 1) / YEARS_IN_CYCLE)
		day += DAYS_IN_CYCLE * back_cycles
		year -= YEARS_IN_CYCLE * back_cycles

	while day < 1:
		@warning_ignore("int_as_enum_without_cast")
		month -= 1
		if month < 0:
			month = (Month.MAXIMUM - 1) as Month
			year -= 1
			if year == 0:
				year = -1
		day += days_in_month()

	if day > DAYS_IN_CYCLE and (year >= 1 or year + YEARS_IN_CYCLE < 0):
		@warning_ignore("integer_division")
		var cycles: int = (day - 1) / DAYS_IN_CYCLE
		day = ((day - 1) % DAYS_IN_CYCLE) + 1
		year += YEARS_IN_CYCLE * cycles

	while true:
		var next_year := year + 1
		if next_year == 0:
			next_year = 1
		var leap_ref_year := year if month <= Month.FEBRUARY else next_year
		var year_span := 366 if is_leap_year(leap_ref_year) else 365
		if day <= year_span:
			break
		day -= year_span
		year = next_year

	while day > days_in_month():
		day -= days_in_month()

		@warning_ignore("int_as_enum_without_cast")
		month += 1

		if month == Month.MAXIMUM:
			month = 0 as Month

		if month == 0:
			year += 1
			if year == 0:
				year = 1


func date_string() -> String:
	return tr("calendar/date").format({
		"month": month_string(month),
		"date": get_ordinal(day),
	})


func year_string() -> String:
	return format_year(year)


@warning_ignore("shadowed_variable")
static func format_year(year: int) -> String:
	if year < 0:
		return TranslationServer.translate("calendar/year.bc") % -year
	elif year < 1500:
		return TranslationServer.translate("calendar/year.ad") % year
	return str(year)


func time_string(show_seconds: bool = true) -> String:
	if show_seconds:
		return "%02d:%02d:%02d" % [hour, minute, second]
	else:
		return "%02d:%02d" % [hour, minute]


func primary_string() -> String:
	if minutes_per_year < 0.1:
		return year_string()
	return tr("calendar/date_year").format({
		"date": date_string(),
		"year": year_string(),
	})
	
	
func to_json() -> Dictionary:
	return {
		"minutes_per_year": minutes_per_year,
		"year": year,
		"month": month,
		"day": day,
		"hour": hour,
		"minute": minute,
		"second": second,
		"last_process_time": last_process_time,
		"paused": paused,
		"update_from_lpt": update_from_lpt
	}


func _to_string() -> String:
	return "Calendar%s" % to_json()


func dupe() -> Calendar:
	return from_json(to_json())
