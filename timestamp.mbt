///|
/// Time handling for Common/Combined Log Format timestamps.
///
/// Web servers usually log their own local wall-clock time together with a
/// numeric UTC offset, so two requests that happened at the very same instant
/// can easily carry different local hours (`13:55:36 +0000` and
/// `14:55:36 +0100`). Every aggregation entry point converts the parsed
/// timestamp to UTC first, which keeps such requests inside one hour bucket
/// instead of splitting them across two.
///
/// Epoch arithmetic uses `Int64` because epoch seconds for the current era do
/// not fit into a 32-bit `Int`.

///|
/// Seconds since `1970-01-01T00:00:00Z` for a log timestamp, or `None` when the
/// value is not a recognizable `dd/Mon/yyyy:HH:MM:SS +zzzz` timestamp.
/// A timestamp without an offset is treated as already being UTC.
fn epoch_seconds(timestamp : String) -> Int64? {
  let chars = timestamp.to_array()
  if chars.length() < 20 {
    return None
  }
  if !at(chars, 2, '/') ||
    !at(chars, 6, '/') ||
    !at(chars, 11, ':') ||
    !at(chars, 14, ':') ||
    !at(chars, 17, ':') {
    return None
  }
  let day = default_or(parse_fixed_int(chars, 0, 2), -1)
  let month = default_or(month_index(String::from_array(chars[3:6])), -1)
  let year = default_or(parse_fixed_int(chars, 7, 4), -1)
  let hour = default_or(parse_fixed_int(chars, 12, 2), -1)
  let minute = default_or(parse_fixed_int(chars, 15, 2), -1)
  let second = default_or(parse_fixed_int(chars, 18, 2), -1)
  if day < 1 || month < 1 || year < 1 || hour < 0 || minute < 0 || second < 0 {
    return None
  }
  if hour > 23 || minute > 59 || second > 60 || day > days_in_month(year, month) {
    return None
  }
  // The sentinel is above the largest real offset (23:59 = 1439 minutes).
  let offset = if chars.length() <= 20 {
    0
  } else {
    match parse_offset(chars, 20) {
      Some(value) => value
      None => 9999
    }
  }
  if offset > 1439 || offset < -1439 {
    return None
  }
  let days = days_from_civil(year.to_int64(), month.to_int64(), day.to_int64())
  let seconds = (hour * 3600 + minute * 60 + second).to_int64()
  Some(days * 86_400L + seconds - offset.to_int64() * 60L)
}

///|
/// Render epoch seconds as a canonical `dd/Mon/yyyy:HH:MM:SS +0000` timestamp.
/// Access records keep their raw timestamp; this function is only used to
/// derive normalized hour buckets and UTC filter prefixes.
fn format_utc(seconds : Int64) -> String {
  let mut days = seconds / 86_400L
  let mut rest = seconds % 86_400L
  if rest < 0L {
    days -= 1L
    rest += 86_400L
  }
  let (year, month, day) = civil_from_days(days)
  let hour = rest / 3_600L
  let minute = rest % 3_600L / 60L
  let second = rest % 60L
  "\{pad(day, 2)}/\{month_name(month)}/\{pad(year, 4)}:\{pad(hour, 2)}" +
  ":\{pad(minute, 2)}:\{pad(second, 2)} +0000"
}

///|
/// Hour bucket key for a timestamp after UTC normalization, or an empty string
/// when the timestamp cannot be parsed.
fn utc_hour(timestamp : String) -> String {
  match epoch_seconds(timestamp) {
    None => ""
    Some(seconds) => {
      let chars = format_utc(seconds).to_array()
      String::from_array(chars[0:14]) + ":00"
    }
  }
}

///|
/// Hour bucket derived from raw timestamp text, used only as a fallback so that
/// unparseable timestamps still appear in reports.
fn local_hour(timestamp : String) -> String {
  let chars = timestamp.to_array()
  let mut colon = 0
  while colon < chars.length() && chars[colon] != ':' {
    colon += 1
  }
  if colon + 3 > chars.length() {
    return ""
  }
  let day = String::from_array(chars[0:colon])
  let hour = String::from_array(chars[colon + 1:colon + 3])
  "\{day}:\{hour}:00"
}

///|
/// Hour bucket for a record: UTC-normalized when the timestamp is understood,
/// otherwise the raw local hour.
fn hour_bucket(timestamp : String) -> String {
  let utc = utc_hour(timestamp)
  if utc != "" {
    utc
  } else {
    local_hour(timestamp)
  }
}

///|
/// Canonical UTC timestamp for a record, falling back to the raw text.
fn utc_timestamp(timestamp : String) -> String {
  match epoch_seconds(timestamp) {
    None => timestamp
    Some(seconds) => format_utc(seconds)
  }
}

///|
/// Numeric UTC offset in minutes, e.g. `+0800` becomes `480`. The offset is
/// subtracted from local wall-clock time when computing epoch seconds.
fn parse_offset(chars : Array[Char], start : Int32) -> Int32? {
  if !at(chars, start, ' ') {
    return None
  }
  let sign = chars[start + 1]
  if sign != '+' && sign != '-' {
    return None
  }
  if start + 6 > chars.length() {
    return None
  }
  let hours = default_or(parse_fixed_int(chars, start + 2, 2), 99)
  let minutes = default_or(parse_fixed_int(chars, start + 4, 2), 99)
  if hours > 23 || minutes > 59 {
    return None
  }
  let total = hours * 60 + minutes
  if sign == '-' {
    Some(-total)
  } else {
    Some(total)
  }
}

///|
fn parse_fixed_int(
  chars : Array[Char],
  start : Int32,
  length : Int32,
) -> Int32? {
  if start < 0 || start + length > chars.length() {
    return None
  }
  let mut value = 0
  let mut index = 0
  while index < length {
    let digit = chars[start + index].to_int() - '0'.to_int()
    if digit < 0 || digit > 9 {
      return None
    }
    value = value * 10 + digit
    index += 1
  }
  Some(value)
}

///|
fn at(chars : Array[Char], index : Int32, expected : Char) -> Bool {
  index >= 0 && index < chars.length() && chars[index] == expected
}

///|
fn month_index(name : String) -> Int32? {
  match name {
    "Jan" => Some(1)
    "Feb" => Some(2)
    "Mar" => Some(3)
    "Apr" => Some(4)
    "May" => Some(5)
    "Jun" => Some(6)
    "Jul" => Some(7)
    "Aug" => Some(8)
    "Sep" => Some(9)
    "Oct" => Some(10)
    "Nov" => Some(11)
    "Dec" => Some(12)
    _ => None
  }
}

///|
fn month_name(month : Int64) -> String {
  match month {
    1L => "Jan"
    2L => "Feb"
    3L => "Mar"
    4L => "Apr"
    5L => "May"
    6L => "Jun"
    7L => "Jul"
    8L => "Aug"
    9L => "Sep"
    10L => "Oct"
    11L => "Nov"
    _ => "Dec"
  }
}

///|
fn days_in_month(year : Int32, month : Int32) -> Int32 {
  let length = if month == 2 {
    if is_leap_year(year) {
      29
    } else {
      28
    }
  } else if month == 4 || month == 6 || month == 9 || month == 11 {
    30
  } else {
    31
  }
  length
}

///|
fn is_leap_year(year : Int32) -> Bool {
  (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
}

///|
fn default_or(value : Int32?, fallback : Int32) -> Int32 {
  match value {
    Some(inner) => inner
    None => fallback
  }
}

///|
fn pad(value : Int64, width : Int32) -> String {
  let digits = value.to_string()
  let mut out = ""
  let mut missing = width - digits.length()
  while missing > 0 {
    out = out + "0"
    missing -= 1
  }
  out + digits
}

///|
/// Days between `1970-01-01` and a proleptic Gregorian date.
fn days_from_civil(year : Int64, month : Int64, day : Int64) -> Int64 {
  let shifted_year = if month <= 2L { year - 1L } else { year }
  let era = (if shifted_year >= 0L {
      shifted_year
    } else {
      shifted_year - 399L
    }) /
    400L
  let year_of_era = shifted_year - era * 400L
  let month_shifted = if month > 2L { month - 3L } else { month + 9L }
  let day_of_year = (153L * month_shifted + 2L) / 5L + day - 1L
  let day_of_era = year_of_era * 365L +
    year_of_era / 4L -
    year_of_era / 100L +
    day_of_year
  era * 146_097L + day_of_era - 719_468L
}

///|
/// Inverse of `days_from_civil` for the same proleptic Gregorian calendar.
fn civil_from_days(days : Int64) -> (Int64, Int64, Int64) {
  let shifted = days + 719_468L
  let era = (if shifted >= 0L { shifted } else { shifted - 146_096L }) /
    146_097L
  let day_of_era = shifted - era * 146_097L
  let year_of_era = (
      day_of_era -
      day_of_era / 1_460L +
      day_of_era / 36_524L -
      day_of_era / 146_096L
    ) /
    365L
  let year = year_of_era + era * 400L
  let day_of_year = day_of_era -
    (365L * year_of_era + year_of_era / 4L - year_of_era / 100L)
  let month_shifted = (5L * day_of_year + 2L) / 153L
  let day = day_of_year - (153L * month_shifted + 2L) / 5L + 1L
  let month = if month_shifted < 10L {
    month_shifted + 3L
  } else {
    month_shifted - 9L
  }
  let year_number = if month <= 2L { year + 1L } else { year }
  (year_number, month, day)
}
