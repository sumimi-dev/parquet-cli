//! Turning Arrow values into JSON values.

use arrow_array::cast::AsArray;
use arrow_array::types::*;
use arrow_array::ArrayRef;
use arrow_schema::{DataType, Field, TimeUnit};
use serde_json::{Map, Value};

/// The name of an Arrow type, in a shape that reads well in JSON.
pub fn data_type_name(data_type: &DataType) -> String {
    match data_type {
        DataType::Utf8 => "utf8".into(),
        DataType::LargeUtf8 => "large_utf8".into(),
        DataType::Utf8View => "utf8_view".into(),
        DataType::Binary => "binary".into(),
        DataType::LargeBinary => "large_binary".into(),
        DataType::BinaryView => "binary_view".into(),
        DataType::FixedSizeBinary(len) => format!("fixed_binary({len})"),
        DataType::Boolean => "bool".into(),
        DataType::Int8 => "int8".into(),
        DataType::Int16 => "int16".into(),
        DataType::Int32 => "int32".into(),
        DataType::Int64 => "int64".into(),
        DataType::UInt8 => "uint8".into(),
        DataType::UInt16 => "uint16".into(),
        DataType::UInt32 => "uint32".into(),
        DataType::UInt64 => "uint64".into(),
        DataType::Float16 => "float16".into(),
        DataType::Float32 => "float32".into(),
        DataType::Float64 => "float64".into(),
        DataType::Decimal128(precision, scale) => format!("decimal128({precision},{scale})"),
        DataType::Decimal256(precision, scale) => format!("decimal256({precision},{scale})"),
        DataType::Date32 => "date32".into(),
        DataType::Date64 => "date64".into(),
        DataType::Time32(unit) => format!("time32({unit:?})"),
        DataType::Time64(unit) => format!("time64({unit:?})"),
        DataType::Timestamp(unit, tz) => match tz {
            Some(tz) => format!("timestamp({unit:?},{tz})"),
            None => format!("timestamp({unit:?})"),
        },
        DataType::Duration(unit) => format!("duration({unit:?})"),
        DataType::Interval(_) => "interval".into(),
        DataType::List(field) => format!("list<{}>", data_type_name(field.data_type())),
        DataType::LargeList(field) => format!("large_list<{}>", data_type_name(field.data_type())),
        DataType::FixedSizeList(field, len) => {
            format!("fixed_list<{}>[{len}]", data_type_name(field.data_type()))
        }
        DataType::ListView(field) => format!("list_view<{}>", data_type_name(field.data_type())),
        DataType::LargeListView(field) => {
            format!("large_list_view<{}>", data_type_name(field.data_type()))
        }
        DataType::Struct(fields) => format!(
            "struct<{}>",
            fields
                .iter()
                .map(|f| f.name().as_str())
                .collect::<Vec<_>>()
                .join(",")
        ),
        DataType::Map(field, _) => format!("map<{}>", data_type_name(field.data_type())),
        DataType::Dictionary(_, value) => format!("dict<{}>", data_type_name(value)),
        DataType::Null => "null".into(),
        other => format!("{other}"),
    }
}

/// One cell of an Arrow array, as JSON.
pub fn cell(array: &ArrayRef, index: usize) -> Value {
    if array.is_null(index) {
        return Value::Null;
    }
    match array.data_type() {
        DataType::Boolean => Value::Bool(array.as_boolean().value(index)),
        DataType::Int8 => Value::from(array.as_primitive::<Int8Type>().value(index) as i64),
        DataType::Int16 => Value::from(array.as_primitive::<Int16Type>().value(index) as i64),
        DataType::Int32 => Value::from(array.as_primitive::<Int32Type>().value(index) as i64),
        DataType::Int64 => Value::from(array.as_primitive::<Int64Type>().value(index)),
        DataType::UInt8 => Value::from(array.as_primitive::<UInt8Type>().value(index) as u64),
        DataType::UInt16 => Value::from(array.as_primitive::<UInt16Type>().value(index) as u64),
        DataType::UInt32 => Value::from(array.as_primitive::<UInt32Type>().value(index) as u64),
        DataType::UInt64 => Value::from(array.as_primitive::<UInt64Type>().value(index)),
        DataType::Float16 => {
            Value::from(f64::from(array.as_primitive::<Float16Type>().value(index)))
        }
        DataType::Float32 => Value::from(array.as_primitive::<Float32Type>().value(index) as f64),
        DataType::Float64 => Value::from(array.as_primitive::<Float64Type>().value(index)),
        DataType::Utf8 => Value::String(array.as_string::<i32>().value(index).to_string()),
        DataType::LargeUtf8 => Value::String(array.as_string::<i64>().value(index).to_string()),
        DataType::Utf8View => Value::String(array.as_string_view().value(index).to_string()),
        DataType::Binary => hex(array.as_binary::<i32>().value(index)),
        DataType::LargeBinary => hex(array.as_binary::<i64>().value(index)),
        DataType::BinaryView => hex(array.as_binary_view().value(index)),
        DataType::FixedSizeBinary(_) => hex(array.as_fixed_size_binary().value(index)),
        DataType::Date32 => Value::String(civil_date(
            array.as_primitive::<Date32Type>().value(index) as i64,
        )),
        DataType::Date64 => Value::String(civil_date(
            array
                .as_primitive::<Date64Type>()
                .value(index)
                .div_euclid(86_400_000),
        )),
        DataType::Time32(unit) => {
            let seconds = match unit {
                TimeUnit::Second => array.as_primitive::<Time32SecondType>().value(index) as i64,
                _ => array.as_primitive::<Time32MillisecondType>().value(index) as i64 / 1000,
            };
            Value::String(civil_time(seconds, false))
        }
        DataType::Time64(unit) => {
            let seconds = match unit {
                TimeUnit::Microsecond => {
                    array.as_primitive::<Time64MicrosecondType>().value(index) / 1_000_000
                }
                _ => array.as_primitive::<Time64NanosecondType>().value(index) / 1_000_000_000,
            };
            Value::String(civil_time(seconds, false))
        }
        DataType::Timestamp(unit, _) => {
            let raw = match unit {
                TimeUnit::Second => array.as_primitive::<TimestampSecondType>().value(index),
                TimeUnit::Millisecond => array
                    .as_primitive::<TimestampMillisecondType>()
                    .value(index),
                TimeUnit::Microsecond => array
                    .as_primitive::<TimestampMicrosecondType>()
                    .value(index),
                TimeUnit::Nanosecond => {
                    array.as_primitive::<TimestampNanosecondType>().value(index)
                }
            };
            Value::String(civil_datetime(raw, *unit))
        }
        DataType::Decimal128(_, scale) => {
            let raw = array.as_primitive::<Decimal128Type>().value(index);
            Value::String(shift_decimal(&raw.to_string(), *scale as u32))
        }
        DataType::Decimal256(_, scale) => {
            let raw = array.as_primitive::<Decimal256Type>().value(index);
            Value::String(shift_decimal(&raw.to_string(), *scale as u32))
        }
        DataType::List(_) => {
            let list = array.as_list::<i32>();
            let values = list.value(index);
            Value::Array((0..values.len()).map(|i| cell(&values, i)).collect())
        }
        DataType::LargeList(_) => {
            let list = array.as_list::<i64>();
            let values = list.value(index);
            Value::Array((0..values.len()).map(|i| cell(&values, i)).collect())
        }
        DataType::FixedSizeList(_, len) => {
            let list = array.as_fixed_size_list();
            let values = list.value(index);
            Value::Array((0..(*len as usize)).map(|i| cell(&values, i)).collect())
        }
        DataType::Struct(_) => {
            let structure = array.as_struct();
            let mut object = Map::new();
            for (i, field) in structure.fields().iter().enumerate() {
                object.insert(field.name().clone(), cell(structure.column(i), index));
            }
            Value::Object(object)
        }
        DataType::Map(_, _) => {
            let map = array.as_map();
            let keys = map.keys();
            let items = map.values();
            let offsets = map.offsets();
            let start = offsets[index] as usize;
            let end = offsets[index + 1] as usize;
            let mut object = Map::new();
            for i in start..end {
                let key = match cell(keys, i) {
                    Value::String(s) => s,
                    other => other.to_string(),
                };
                object.insert(key, cell(items, i));
            }
            Value::Object(object)
        }
        DataType::Dictionary(_, _) => {
            let dictionary = array.as_dictionary::<Int32Type>();
            let key = dictionary.keys().value(index);
            let values = dictionary.values();
            cell(values, key as usize)
        }
        _ => Value::String(format!("<{}>", data_type_name(array.data_type()))),
    }
}

/// A whole row of an Arrow batch, as a JSON object keyed by column name.
pub fn row_object(batch: &arrow_array::RecordBatch, index: usize) -> Map<String, Value> {
    let mut object = Map::new();
    for (i, field) in batch.schema().fields().iter().enumerate() {
        object.insert(field.name().clone(), cell(batch.column(i), index));
    }
    object
}

/// The JSON form of a schema field, with its children.
pub fn field_json(field: &Field) -> Value {
    let mut object = Map::new();
    object.insert("name".into(), Value::String(field.name().clone()));
    object.insert(
        "type".into(),
        Value::String(data_type_name(field.data_type())),
    );
    object.insert("nullable".into(), Value::Bool(field.is_nullable()));
    match field.data_type() {
        DataType::Struct(fields) => {
            let children: Vec<Value> = fields.iter().map(|f| field_json(f.as_ref())).collect();
            object.insert("children".into(), Value::Array(children));
        }
        DataType::List(inner)
        | DataType::LargeList(inner)
        | DataType::ListView(inner)
        | DataType::LargeListView(inner)
        | DataType::FixedSizeList(inner, _) => {
            object.insert("children".into(), Value::Array(vec![field_json(inner)]));
        }
        DataType::Map(inner, _) => {
            object.insert("children".into(), Value::Array(vec![field_json(inner)]));
        }
        _ => {}
    }
    Value::Object(object)
}

fn hex(bytes: &[u8]) -> Value {
    Value::String(bytes.iter().map(|b| format!("{b:02x}")).collect())
}

/// How many bytes a value takes in the file, before it is encoded.
///
/// This is what the dictionary is weighed against: a dictionary has to hold
/// every different value, so what matters is not how many different values
/// there are but how big they are.
pub fn size_of(array: &ArrayRef, index: usize) -> usize {
    if array.is_null(index) {
        return 0;
    }
    match array.data_type() {
        DataType::Boolean => 1,
        DataType::Int8 | DataType::UInt8 => 1,
        DataType::Int16 | DataType::UInt16 | DataType::Float16 => 2,
        DataType::Int32 | DataType::UInt32 | DataType::Float32 => 4,
        DataType::Date32 | DataType::Time32(_) => 4,
        DataType::Int64 | DataType::UInt64 | DataType::Float64 => 8,
        DataType::Date64 | DataType::Time64(_) | DataType::Timestamp(_, _) => 8,
        DataType::Duration(_) => 8,
        DataType::Decimal128(_, _) => 16,
        DataType::Decimal256(_, _) => 32,
        DataType::Utf8 => array.as_string::<i32>().value(index).len(),
        DataType::LargeUtf8 => array.as_string::<i64>().value(index).len(),
        DataType::Utf8View => array.as_string_view().value(index).len(),
        DataType::Binary => array.as_binary::<i32>().value(index).len(),
        DataType::LargeBinary => array.as_binary::<i64>().value(index).len(),
        DataType::BinaryView => array.as_binary_view().value(index).len(),
        DataType::FixedSizeBinary(length) => *length as usize,
        _ => 8,
    }
}

/// Days since the epoch as `YYYY-MM-DD`.
fn civil_date(days: i64) -> String {
    let (year, month, day) = civil_from_days(days);
    format!("{year:04}-{month:02}-{day:02}")
}

/// A timestamp as `YYYY-MM-DDTHH:MM:SS[.fff]Z`.
fn civil_datetime(raw: i64, unit: TimeUnit) -> String {
    let (seconds, fraction) = match unit {
        TimeUnit::Second => (raw, String::new()),
        TimeUnit::Millisecond => (
            raw.div_euclid(1_000),
            format!(".{:03}", raw.rem_euclid(1_000)),
        ),
        TimeUnit::Microsecond => (
            raw.div_euclid(1_000_000),
            format!(".{:06}", raw.rem_euclid(1_000_000)),
        ),
        TimeUnit::Nanosecond => (
            raw.div_euclid(1_000_000_000),
            format!(".{:09}", raw.rem_euclid(1_000_000_000)),
        ),
    };
    let days = seconds.div_euclid(86_400);
    let rest = seconds.rem_euclid(86_400);
    let (year, month, day) = civil_from_days(days);
    format!(
        "{year:04}-{month:02}-{day:02}T{:02}:{:02}:{:02}{fraction}Z",
        rest / 3600,
        (rest % 3600) / 60,
        rest % 60
    )
}

/// A time of day as `HH:MM:SS[.fff]`.
fn civil_time(raw: i64, fractional: bool) -> String {
    let (seconds, fraction) = if fractional {
        (
            raw.div_euclid(1_000),
            format!(".{:03}", raw.rem_euclid(1_000)),
        )
    } else {
        (raw, String::new())
    };
    format!(
        "{:02}:{:02}:{:02}{fraction}",
        seconds / 3600,
        (seconds % 3600) / 60,
        seconds % 60
    )
}

/// Days since the epoch as a civil date (Howard Hinnant's algorithm).
fn civil_from_days(days: i64) -> (i64, u32, u32) {
    let z = days + 719_468;
    let era = if z >= 0 { z } else { z - 146_096 } / 146_097;
    let day_of_era = (z - era * 146_097) as u64;
    let year_of_era =
        (day_of_era - day_of_era / 1460 + day_of_era / 36_524 - day_of_era / 146_096) / 365;
    let year = year_of_era as i64 + era * 400;
    let day_of_year = day_of_era - (365 * year_of_era + year_of_era / 4 - year_of_era / 100);
    let mp = (5 * day_of_year + 2) / 153;
    let day = (day_of_year - (153 * mp + 2) / 5 + 1) as u32;
    let month = if mp < 10 { mp + 3 } else { mp - 9 } as u32;
    (if month <= 2 { year + 1 } else { year }, month, day)
}

/// Put the decimal point where the scale says it is.
fn shift_decimal(text: &str, scale: u32) -> String {
    if scale == 0 {
        return text.to_string();
    }
    let negative = text.starts_with('-');
    let digits = text.trim_start_matches('-');
    let padded = if (digits.len() as u32) <= scale {
        format!(
            "{}{}",
            "0".repeat(scale as usize + 1 - digits.len()),
            digits
        )
    } else {
        digits.to_string()
    };
    let split = padded.len() - scale as usize;
    let sign = if negative { "-" } else { "" };
    format!("{sign}{}.{}", &padded[..split], &padded[split..])
}
