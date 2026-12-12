# Физическая модель базы замеров КВД в PostgreSQL

Модель реализует [восемь сущностей логической схемы](logical_model.md). Центральная таблица `well_measurements.pressure_reading` хранит один отсчёт абсолютного давления на глубине манометра. Ряд определяется по `record_id`, а скважина и время её остановки находятся через запись манометра и исследование.

![Физическая модель базы замеров КВД в PostgreSQL](physical_model.png)

Диаграмма выполнена в нотации «Вороньи лапки». Линии соединяют строки конкретных первичных и внешних ключей. Две черты означают «ровно один», кружок и воронья лапка — «ноль или много». `PK` обозначает первичный ключ, `FK` — внешний. В таблицах указаны нативные типы PostgreSQL и ограничения `UNIQUE` и `NOT NULL`. [Редактируемые схемы в draw.io](well_measurements.drawio)

## Развёртывание

Скрипт [01_create_schema.sql](../ddl/01_create_schema.sql) рассчитан на PostgreSQL 15. Из корня проекта его можно выполнить командой:

```powershell
psql -d имя_базы -v ON_ERROR_STOP=1 -f ddl/01_create_schema.sql
```

Для первого запуска нужна база без схемы `well_measurements`. Расширение `btree_gist` должно быть доступно на сервере. Скрипт подключает его, если оно ещё отсутствует. Для установки расширения нужны соответствующие права в базе. Все изменения применяются одной транзакцией. [PostgreSQL 15 об исключающих ограничениях для диапазонов](https://www.postgresql.org/docs/15/rangetypes.html#RANGETYPES-CONSTRAINT)

## Типы данных

| Тип PostgreSQL | Где применяется |
|---|---|
| `UUID` | Все PK и FK. Для PK задано `DEFAULT gen_random_uuid()`. |
| `TIMESTAMPTZ` | Дата и время замеров, остановки, наблюдения, интервалов дебита и интерпретации. Полное имя — `TIMESTAMP WITH TIME ZONE`. |
| `TEXT` | Коды, наименования, ссылки на источник, метод и статус качества. |
| `NUMERIC` | Давление, дебит, глубина, проницаемость и скин-фактор. |
| `INTEGER` | Номер версии интерпретации. |

На диаграмме обязательные поля помечены `NOT NULL`. Дополнительные правила заданы именованными `CHECK`: непустые текстовые значения, конечные числа и даты, допустимые статусы `accepted`, `suspect`, `rejected`.

Все PK генерируются встроенной функцией PostgreSQL. [PostgreSQL 15 о UUID](https://www.postgresql.org/docs/15/functions-uuid.html)

Все столбцы обязательны, кроме окончания наблюдения и трёх оценок в интерпретации. При сохранении интерпретации требуется хотя бы одна из этих оценок. Для исходных временных меток при загрузке указывается смещение или используется подтверждённая зона исходника. Рекомендуемая настройка сеанса для импорта и проверки — `SET TIME ZONE 'UTC'`. [PostgreSQL 15 о хранении и выводе времени](https://www.postgresql.org/docs/15/datatype-datetime.html#DATATYPE-DATETIME-INPUT)

## Таблицы, связи и ограничения

| Таблица | Первичный ключ | Дополнительные ограничения |
|---|---|---|
| `field` | `field_id` | `UNIQUE (field_code)`. |
| `well` | `well_id` | `UNIQUE (field_id, well_code)`. |
| `well_test` | `test_id` | Уникальны код исследования и пара `(well_id, shut_in_at)`. Начало наблюдения не позже остановки, известный конец позже остановки. |
| `rate_interval` | `rate_interval_id` | Уникальны `(test_id, interval_started_at)`. Длительность положительна, дебит неотрицателен. GiST-ограничение исключает пересечение интервалов `[начало, конец)` в одном исследовании. Конец интервала не позже остановки. |
| `gauge` | `gauge_id` | `UNIQUE (manufacturer, model, serial_number)`. |
| `pressure_record` | `record_id` | `UNIQUE (test_id, record_code)`. Глубина положительна. Исследование, прибор и глубина фиксируются при создании ряда. |
| **`pressure_reading`** | `reading_id` | `UNIQUE (record_id, measured_at)`. Замер попадает в период наблюдения, а принятое давление строго положительно. Сомнительные и отклонённые числовые показания можно сохранить для проверки качества. |
| `interpretation` | `interpretation_id` | `UNIQUE (record_id, version_no)`, версия от 1. Окно положительной длительности и лежит в завершённом периоде восстановления. Обработка выполнена в момент окончания окна или позже. Заданные пластовое давление и проницаемость положительны. |

### Какие ключи соединяют таблицы

| Родительский ключ (PK) | Дочерний ключ (FK) |
|---|---|
| `well_measurements.field.field_id` | `well_measurements.well.field_id` |
| `well_measurements.well.well_id` | `well_measurements.well_test.well_id` |
| `well_measurements.well_test.test_id` | `well_measurements.rate_interval.test_id` |
| `well_measurements.well_test.test_id` | `well_measurements.pressure_record.test_id` |
| `well_measurements.gauge.gauge_id` | `well_measurements.pressure_record.gauge_id` |
| **`well_measurements.pressure_record.record_id`** | **`well_measurements.pressure_reading.record_id`** |
| `well_measurements.pressure_record.record_id` | `well_measurements.interpretation.record_id` |

Все перечисленные PK и FK имеют тип `UUID`. Каждый FK обязателен. Кратность каждой связи со стороны родителя — от нуля до многих дочерних строк.

`ON DELETE CASCADE` применяется для интервалов дебита исследования и отсчётов ряда. Остальные внешние ключи используют `ON DELETE RESTRICT`. Например, готовая интерпретация защищает исходный ряд. При попытке удалить защищённый ряд откатывается весь оператор вместе с возможным каскадом. [Политика удаления и примеры](integrity_and_lifecycle.md)

Точка разветвления у `well_measurements.well_test.test_id` показывает, что на этот ключ отдельно ссылаются интервал дебита и запись манометра.

### Проверки времени и загрузка

- Триггеры сопоставляют границы интервалов дебита, отсчётов давления и окон интерпретации с временем родительского исследования. Изменение расписания проверяется по уже сохранённым данным.
- При создании интерпретации, изменении её окна или ряда проверяется наличие хотя бы одного принятого отсчёта в границах окна включительно. Прямое изменение или удаление отсчётов тоже должно сохранять хотя бы одну принятую точку в каждом затронутом окне. Достаточность данных для метода оценивает инженер.
- При параллельной загрузке и изменении расписания проверки используют общую строку исследования. Пакет `INSERT` обновляет её служебно один раз на затронутое исследование. При конфликте сериализации PostgreSQL откатывает транзакцию, которую вызывающая сторона может повторить.
- При повторном импорте ряд идентифицируется по `(test_id, record_code)`, отсчёт — по `(record_id, measured_at)`. Импортёр должен сверять давление с уже сохранённым отсчётом. Совпадающее значение пропускается с сохранением назначенного качества. Расхождение в давлении требует проверки. Уникальный ключ защищает таблицу от вставки дубля.

### Индексы

- Индекс уникальности `(record_id, measured_at)` поддерживает поиск отсчёта по его естественному ключу и чтение любого ряда по времени.
- Частичный B-tree `pressure_reading_accepted_idx` предназначен для выборок принятых замеров. Фактический выбор плана зависит от данных и селективности.
- B-tree `pressure_record_gauge_idx` поддерживает поиск рядов по прибору. Остальные внешние ключи покрываются начальными столбцами составных уникальных индексов.
- GiST-индекс создаётся исключающим ограничением `rate_interval_overlap_excl` и используется для проверки пересечения интервалов дебита.

### Получение точек КВД для одного ряда

```sql
SELECT
    reading.measured_at,
    EXTRACT(EPOCH FROM reading.measured_at - test.shut_in_at) AS elapsed_s,
    reading.pressure_mpa
FROM well_measurements.pressure_reading AS reading
JOIN well_measurements.pressure_record AS record USING (record_id)
JOIN well_measurements.well_test AS test USING (test_id)
WHERE test.test_code = 'TEST-017'
  AND record.record_code = 'MAIN-01'
  AND reading.quality_status = 'accepted'
  AND reading.measured_at >= test.shut_in_at
  AND (test.observation_ended_at IS NULL
       OR reading.measured_at <= test.observation_ended_at)
ORDER BY reading.measured_at;
```
