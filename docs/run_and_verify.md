# Запуск и проверка

## PostgreSQL и результаты проверок

Подготовьте пустую учебную базу `well_coursework` на PostgreSQL 15. У пользователя должны быть права создавать схемы. Команды используют стандартные настройки подключения `psql`, например `PGHOST`, `PGPORT` и `PGUSER`.

```text
psql -X -v ON_ERROR_STOP=1 -d well_coursework -f run.psql
psql -X -v ON_ERROR_STOP=1 -d well_coursework -f queries/01_business_questions.sql
```

| Этап | Контрольный результат |
|---|---|
| Схема и демонстрационные данные | 4 месторождения, 24 скважины, 288 исследований, 361 ряд, 143 689 замеров, 304 результата интерпретации. |
| Разложение до 3НФ | В учебном наборе 3 ряда и 8 замеров. Скрипты показывают вставку, обновление и удаление на временных копиях. |
| Целостность | `OK`. Тестовые строки откатываются. |
| Пять бизнес-вопросов | Для `TEST-017 / MAIN-01` 396 принятых постостановочных точек. В `TEST-018` виден десятиминутный пробел дебита. |

Для повторной загрузки основной схемы выполните `data/02_seed_demo.sql`. [Автоматическая проверка PostgreSQL 15](../.github/workflows/postgresql.yml)

Для эксперимента с индексами используется `queries/03_explain_indexes.sql`. Чтобы отдельно проверить функцию расчёта доли проблемных замеров, выполните `ddl/03_problem_percent_function.sql`, затем `queries/05_check_problem_percent_function.sql`.

## Что показывает витрина

Витрина запускается отдельно. Для первого запуска выполните по порядку `mart/01_star.sql`, `mart/02_dimensions.sql`, `mart/03_refresh_fact.sql` и `mart/04_validate_and_report.sql`. Для её исторических периодов требуется расширение `btree_gist`.

```mermaid
erDiagram
    DIM_DATE ||--o{ FACT_RECORD : event_date
    DIM_WELL ||--o{ FACT_RECORD : well_key
    DIM_GAUGE ||--o{ FACT_RECORD : gauge_id
```

`fact_record` содержит одну строку на ряд завершённого исследования с замерами от остановки до конца наблюдения. `dim_date` задаёт дату остановки в UTC, `dim_gauge` описывает прибор, `dim_well` хранит исторические версии отчётной группы скважины. Для каждой версии есть собственный `well_key`. При загрузке факта выбирается версия, которая действовала на момент остановки. [Зерно по Кимбаллу](https://www.kimballgroup.com/data-warehouse-business-intelligence-resources/kimball-techniques/dimensional-modeling-techniques/grain/) · [SCD типа 2 по Кимбаллу](https://www.kimballgroup.com/data-warehouse-business-intelligence-resources/kimball-techniques/dimensional-modeling-techniques/type-2/)

Контрольный результат в PostgreSQL — 361 факт, 288 дат, 12 приборов и 25 версий скважин. Скважина `W-017` перешла в группу B с 1 августа 2025 года в 00:00 UTC. В отчёте 4 ранних ряда остались в группе A, 9 поздних относятся к группе B. Повторная загрузка сохраняет эти количества.

[Загрузка фактов](../mart/03_refresh_fact.sql) группирует замеры по рядам. `MIN` и `MAX` находят время первой и последней принятых точек, а соединение по ряду и времени подставляет давление. Версия скважины выбирается по времени остановки и её периоду действия. [Сверка результата](../mart/04_validate_and_report.sql) выполняется отдельно.

Для контроля качества суммируют число точек по статусам, а процент считают из сумм. Основной и резервный ряды одной остановки создают отдельные факты. Поэтому для количества исследований по коду нужен отдельный `count(DISTINCT test_code)`. Оценка пластового давления в этот факт не входит, поскольку у одного ряда может быть несколько версий расчёта. [Отчёт и сверка](../mart/04_validate_and_report.sql)

## Воспроизведение графиков

Понадобятся Python 3 и Matplotlib. Экспорт перезаписывает CSV по указанному пути, построитель обновляет два PNG в папке `docs/figures`.

```text
python -m pip install matplotlib
psql -X -v ON_ERROR_STOP=1 -d well_coursework --csv -f queries/04_plot_data.sql -o plot_data.csv
python scripts/plot.py plot_data.csv --out docs/figures
```

[SQL для выгрузки](../queries/04_plot_data.sql) · [Скрипт построения](../scripts/plot.py) · [Давление](figures/pressure_buildup.png) · [Дебит](figures/rate_history.png)
