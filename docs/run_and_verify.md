# Запуск и проверка

## PostgreSQL и результаты проверок

Подготовьте пустую учебную базу `well_coursework` на PostgreSQL 15. У пользователя должны быть права создавать схемы и установить `btree_gist`. Команды используют стандартные настройки подключения `psql`, например `PGHOST`, `PGPORT` и `PGUSER`.

```text
psql -X -v ON_ERROR_STOP=1 -d well_coursework -f run.psql
psql -X -v ON_ERROR_STOP=1 -d well_coursework -f queries/01_business_questions.sql
psql -X -v ON_ERROR_STOP=1 -d well_coursework -f queries/03_explain_indexes.sql
```

| Этап | Контрольный результат |
|---|---|
| Схема и демонстрационные данные | 4 месторождения, 24 скважины, 288 исследований, 361 ряд, 143 689 замеров, 304 версии интерпретации. |
| Разложение до 3НФ | Четыре строки совпадают с восстановленными по ключам. Проверка рассматривает оба направления `EXCEPT ALL`. |
| Целостность и функция | `OK`, восстановление 50,00% для аргументов 10, 12 и 14. Тестовые строки откатываются. |
| Пять бизнес-вопросов | Для `TEST-017 / MAIN-01` 396 принятых постостановочных точек. В `TEST-018` виден десятиминутный пробел дебита. |
| Витрина | 361 факт, 25 версий скважин. Для `DEMO-03 / W-017` четыре ряда в группе A и девять в группе B. |
| Индексы | Шесть фактических планов в формате JSON, по два для каждого кандидата. |

Для повторной загрузки выполните `data/02_seed_demo.sql`, `mart/02_dimensions.sql`, `mart/03_refresh_fact.sql` и `mart/04_validate_and_report.sql` в указанном порядке. Первое создание схем рассчитано на пустую базу. [Автоматическая проверка PostgreSQL 15](../.github/workflows/postgresql.yml)

## Что показывает витрина

```mermaid
erDiagram
    DIM_DATE ||--o{ FACT_RECORD : event_date
    DIM_WELL ||--o{ FACT_RECORD : well_key
    DIM_GAUGE ||--o{ FACT_RECORD : gauge_id
```

`fact_record` содержит одну строку на ряд манометра завершённого исследования при наличии точек после остановки. `dim_date` задаёт дату остановки в UTC, `dim_gauge` описывает прибор, `dim_well` хранит исторические версии отчётной группы скважины. Для каждой версии есть собственный `well_key`, и версия выбирается по полуоткрытому интервалу действия на момент остановки. `W-017` относится к группе B начиная с 1 августа 2025 года в 00:00 UTC. Ранние ряды остаются в группе A. [Зерно по Кимбаллу](https://www.kimballgroup.com/data-warehouse-business-intelligence-resources/kimball-techniques/dimensional-modeling-techniques/grain/) · [SCD типа 2 по Кимбаллу](https://www.kimballgroup.com/data-warehouse-business-intelligence-resources/kimball-techniques/dimensional-modeling-techniques/type-2/)

Для контроля качества суммируют число точек по статусам, а процент считают из сумм. Основной и резервный ряды одной остановки создают отдельные факты. Поэтому для количества исследований по коду нужен отдельный `count(DISTINCT test_code)`. Оценка пластового давления в этот факт не входит, поскольку у одного ряда может быть несколько версий расчёта. [Отчёт и сверка](../mart/04_validate_and_report.sql)

## Воспроизведение графиков

Понадобятся Python 3 и Matplotlib. Экспорт перезаписывает CSV по указанному пути, построитель обновляет два PNG в папке `docs/figures`.

```text
python -m pip install matplotlib
psql -X -v ON_ERROR_STOP=1 -d well_coursework --csv -f queries/04_plot_data.sql -o plot_data.csv
python scripts/plot.py plot_data.csv --out docs/figures
```

[SQL для выгрузки](../queries/04_plot_data.sql) · [Скрипт построения](../scripts/plot.py) · [Давление](figures/pressure_buildup.png) · [Дебит](figures/rate_history.png)
