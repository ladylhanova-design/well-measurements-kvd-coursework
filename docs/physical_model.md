# Физическая модель базы замеров КВД в PostgreSQL

Модель реализует [восемь сущностей логической схемы](logical_model.md). Центральная таблица `well_measurements.pressure_reading` хранит один отсчёт абсолютного давления на глубине манометра. Ряд определяется по `series_id`, а скважина и время её остановки находятся через ряд и исследование.

![Физическая модель базы замеров КВД в PostgreSQL](physical_model.png)

Диаграмма выполнена в нотации «Вороньи лапки». Линии соединяют строки конкретных первичных и внешних ключей. Две черты означают «ровно один», кружок и воронья лапка — «ноль или много». `PK` обозначает первичный ключ, `FK` — внешний. В таблицах указаны нативные типы PostgreSQL и ограничения `UNIQUE` и `NOT NULL`. [Редактируемые схемы в draw.io](well_measurements.drawio)

## Развёртывание

Скрипт [01_create_schema.sql](../ddl/01_create_schema.sql) рассчитан на PostgreSQL 15. Из корня проекта его можно выполнить командой:

```powershell
psql -d имя_базы -v ON_ERROR_STOP=1 -f ddl/01_create_schema.sql
```

Для первого запуска нужна база без схемы `well_measurements`. Расширение `btree_gist` подключается отдельно скриптом витрины для проверки её исторических периодов.

## Типы данных

| Тип PostgreSQL | Где применяется |
|---|---|
| `UUID` | Все PK и FK. Для PK задано `DEFAULT gen_random_uuid()`. |
| `TIMESTAMPTZ` | Дата и время замеров, остановки, наблюдения, интервалов дебита и интерпретации. Полное имя — `TIMESTAMP WITH TIME ZONE`. |
| `TEXT` | Название месторождения и изготовитель манометра. |
| `VARCHAR(32)` | Коды месторождения, скважины, исследования и ряда. |
| `VARCHAR(64)`, `VARCHAR(8)` | Модель и серийный номер прибора, статус качества соответственно. |
| `NUMERIC(9,2)`, `NUMERIC(7,2)` | Дебит и глубина соответственно. |
| `NUMERIC(7,4)`, `NUMERIC(6,3)` | Измеренное и оценённое пластовое давление соответственно. |
| `NUMERIC(10,4)`, `NUMERIC(6,2)` | Проницаемость и скин-фактор соответственно. |

На диаграмме обязательные поля помечены `NOT NULL`. Именованные ограничения `CHECK` проверяют непустые текстовые значения, порядок дат, допустимые статусы `accepted`, `suspect`, `rejected` и условия для числовых полей.

Все PK генерируются встроенной функцией PostgreSQL. [PostgreSQL 15 о UUID](https://www.postgresql.org/docs/15/functions-uuid.html)

Все столбцы обязательны, кроме окончания наблюдения и трёх оценок в интерпретации. При сохранении интерпретации требуется хотя бы одна из этих оценок. Для исходных временных меток при загрузке указывается смещение или используется подтверждённая зона исходника. Рекомендуемая настройка сеанса для импорта и проверки — `SET TIME ZONE 'UTC'`. [PostgreSQL 15 о хранении и выводе времени](https://www.postgresql.org/docs/15/datatype-datetime.html#DATATYPE-DATETIME-INPUT)

## Таблицы, связи и ограничения

| Таблица | Первичный ключ | Дополнительные ограничения |
|---|---|---|
| `field` | `field_id` | `UNIQUE (field_code)`. |
| `well` | `well_id` | `UNIQUE (field_id, well_code)`. |
| `well_test` | `test_id` | Уникальны код исследования и пара `(well_id, shut_in_at)`. Начало наблюдения не позже остановки, известный конец позже остановки. |
| `rate_interval` | `rate_interval_id` | Уникальны `(test_id, interval_started_at)`. Длительность положительна, дебит неотрицателен. Пересечения проверяют при подготовке данных. |
| `gauge` | `gauge_id` | `UNIQUE (manufacturer, model, serial_number)`. |
| `pressure_series` | `series_id` | `UNIQUE (test_id, series_code)`. Глубина положительна. |
| **`pressure_reading`** | `reading_id` | `UNIQUE (series_id, measured_at)`. Принятое давление строго положительно. Сомнительные и отклонённые числовые показания можно сохранить для проверки качества. |
| `interpretation` | `interpretation_id` | Повторные оценки сравниваются по времени обработки. Окно положительной длительности. Обработка выполнена в момент окончания окна или позже. Заданные пластовое давление и проницаемость положительны. |

### Какие ключи соединяют таблицы

| Родительский ключ (PK) | Дочерний ключ (FK) |
|---|---|
| `well_measurements.field.field_id` | `well_measurements.well.field_id` |
| `well_measurements.well.well_id` | `well_measurements.well_test.well_id` |
| `well_measurements.well_test.test_id` | `well_measurements.rate_interval.test_id` |
| `well_measurements.well_test.test_id` | `well_measurements.pressure_series.test_id` |
| `well_measurements.gauge.gauge_id` | `well_measurements.pressure_series.gauge_id` |
| **`well_measurements.pressure_series.series_id`** | **`well_measurements.pressure_reading.series_id`** |
| `well_measurements.pressure_series.series_id` | `well_measurements.interpretation.series_id` |

Все перечисленные PK и FK имеют тип `UUID`. Каждый FK обязателен. Кратность каждой связи со стороны родителя — от нуля до многих дочерних строк.

`ON DELETE CASCADE` применяется для интервалов дебита исследования и отсчётов ряда. Остальные внешние ключи используют `ON DELETE RESTRICT`. Например, готовая интерпретация защищает исходный ряд. При попытке удалить защищённый ряд откатывается весь оператор вместе с возможным каскадом. [Политика удаления и примеры](integrity_and_lifecycle.md)

На `well_measurements.well_test.test_id` отдельно ссылаются интервал дебита и ряд замеров давления.

### Проверки времени и загрузка

- Даты в одной строке проверяются через `CHECK`. Например, начало интервала должно быть раньше окончания.
- Сопоставление времени замера, дебита и интерпретации с расписанием связанного исследования выполняют при загрузке и анализе данных. DDL автоматически проверяет существование связанной строки по внешнему ключу.
- При повторном импорте ряд идентифицируется по `(test_id, series_code)`, отсчёт — по `(series_id, measured_at)`. Импортёр должен сверять давление с уже сохранённым отсчётом. Совпадающее значение пропускается с сохранением назначенного качества. Расхождение в давлении требует проверки. Уникальный ключ защищает таблицу от вставки дубля.

### Индексы

- Индекс уникальности `(series_id, measured_at)` поддерживает поиск отсчёта по его естественному ключу и чтение любого ряда по времени.

Отдельные индексы для эксперимента находятся в [04_index_candidates.sql](../ddl/04_index_candidates.sql).

### Получение точек КВД для одного ряда

```sql
SELECT
    reading.measured_at,
    EXTRACT(EPOCH FROM reading.measured_at - test.shut_in_at) AS elapsed_s,
    reading.pressure_mpa
FROM well_measurements.pressure_reading AS reading
JOIN well_measurements.pressure_series AS record USING (series_id)
JOIN well_measurements.well_test AS test USING (test_id)
WHERE test.test_code = 'TEST-017'
  AND record.series_code = 'MAIN-01'
  AND reading.quality_status = 'accepted'
  AND reading.measured_at >= test.shut_in_at
  AND (test.observation_ended_at IS NULL
       OR reading.measured_at <= test.observation_ended_at)
ORDER BY reading.measured_at;
```
