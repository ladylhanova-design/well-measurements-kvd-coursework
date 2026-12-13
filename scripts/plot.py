"""Build report figures from the CSV exported by queries/04_plot_data.sql."""

import argparse
import csv
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt


PRESSURE = "#14675C"
FLAG = "#A23424"
INK = "#20384A"
GRID = "#DCE6ED"
REFERENCE = "#556D82"


def style(axis):
    axis.grid(color=GRID, linewidth=0.75)
    axis.set_axisbelow(True)
    axis.spines[["top", "right"]].set_visible(False)
    axis.tick_params(colors=INK, labelsize=10)


def pressure_axes(axis, accepted, flagged, upper_minutes):
    shown = [row for row in accepted if 0 <= float(row["from_s"]) / 60 <= upper_minutes]
    excluded = [row for row in flagged if 0 <= float(row["from_s"]) / 60 <= upper_minutes]
    axis.plot(
        [float(row["from_s"]) / 60 for row in shown],
        [float(row["pressure_mpa"]) for row in shown],
        color=PRESSURE, linewidth=2, label="Принятые точки",
    )
    axis.scatter(
        [float(row["from_s"]) / 60 for row in excluded],
        [float(row["pressure_mpa"]) for row in excluded],
        marker="x", s=72, linewidths=1.8, color=FLAG, zorder=5, label="Точки вне рабочей КВД",
    )
    style(axis)
    axis.set_xlim(0, upper_minutes)
    axis.set_xlabel("Время после остановки, мин")
    axis.set_ylabel("Абсолютное давление, МПа")


def plot_pressure(rows, output):
    points = [row for row in rows if row["series"] == "pressure"]
    accepted = [row for row in points if row["quality_status"] == "accepted"]
    flagged = [row for row in points if row["quality_status"] != "accepted"]
    if not accepted or not flagged:
        raise ValueError("Для графика нужны принятые и исключённые точки TEST-017.")

    fig, (full, early) = plt.subplots(1, 2, figsize=(11.8, 4.5), layout="constrained")
    fig.suptitle("Восстановление забойного давления · TEST-017, ряд MAIN-01",
                 x=0.02, ha="left", fontsize=16, fontweight="bold", color=INK)
    pressure_axes(full, accepted, flagged, 240)
    pressure_axes(early, accepted, flagged, 5)
    full.set_title("Четыре часа наблюдения", loc="left")
    early.set_title("Первые пять минут", loc="left")
    early.legend(loc="lower right", frameon=False, fontsize=9)
    fig.supxlabel("Синтетические данные · отсчёт времени начинается с фактической остановки",
                  fontsize=9, color=REFERENCE)
    fig.savefig(output, dpi=175, facecolor="white", bbox_inches="tight")
    plt.close(fig)


def plot_rates(rows, output):
    rates = [row for row in rows if row["series"] == "rate"]
    if {row["test_code"] for row in rates} != {"TEST-017", "TEST-018"}:
        raise ValueError("Не хватает интервалов дебита для сопоставления двух исследований.")

    max_rate = max(float(row["liquid_rate_m3_day"]) for row in rates)
    fig, panels = plt.subplots(2, 1, figsize=(9.4, 5.3), sharex=True, sharey=True, layout="constrained")
    fig.suptitle("История дебита перед остановкой", x=0.02, ha="left",
                 fontsize=16, fontweight="bold", color=INK)
    for axis, test_code in zip(panels, ("TEST-017", "TEST-018")):
        intervals = sorted(
            (float(row["from_s"]) / 3600, float(row["to_s"]) / 3600, float(row["liquid_rate_m3_day"]))
            for row in rates if row["test_code"] == test_code
        )
        for start, end, rate in intervals:
            axis.hlines(rate, start, end, color=PRESSURE, linewidth=3)
        for previous, following in zip(intervals, intervals[1:]):
            if following[0] > previous[1]:
                axis.axvspan(previous[1], following[0], color="#F1C7AB", alpha=0.7)
                axis.text((previous[1]+following[0])/2, max_rate * 1.07, "Нет данных", ha="center",
                          fontsize=9, color=FLAG)
            else:
                axis.vlines(previous[1], previous[2], following[2], color=PRESSURE, linewidth=1.2)
        axis.axvline(0, color=REFERENCE, linestyle="--", linewidth=1.1)
        axis.set_title(test_code, loc="left")
        style(axis)
        axis.set_xlim(-6.1, 0.22)
        axis.set_ylim(0, max_rate * 1.2)
        axis.set_ylabel("Дебит жидкости, м³/сут")
    panels[-1].set_xlabel("Часы относительно остановки (0)")
    fig.supxlabel("Синтетические данные · разрыв на линии обозначает неизвестный дебит",
                  fontsize=9, color=REFERENCE)
    fig.savefig(output, dpi=175, facecolor="white", bbox_inches="tight")
    plt.close(fig)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("csv_file", type=Path)
    parser.add_argument("--out", type=Path, default=Path("docs/figures"))
    args = parser.parse_args()
    with args.csv_file.open(encoding="utf-8-sig", newline="") as stream:
        rows = list(csv.DictReader(stream))
    args.out.mkdir(parents=True, exist_ok=True)
    plot_pressure(rows, args.out / "pressure_buildup.png")
    plot_rates(rows, args.out / "rate_history.png")


if __name__ == "__main__":
    main()
