module eventAck {
  pure def acknowledge(saved: int, event: int, inspect: bool, durable: bool): int =
    if (not(inspect) and durable and event == saved + 1) event else saved
}
