def round_rowcount(value: int) -> int:
    if value == 0:
        return 0

    magnitude = abs(value)
    place_value = 10 ** max(0, len(str(magnitude)) - 2)
    rounded = ((magnitude + place_value // 2) // place_value) * place_value
    return rounded if value > 0 else -rounded
