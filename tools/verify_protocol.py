#!/usr/bin/env python3
"""Verifica a implementação do protocolo do Tripper Pod.

Espelha a lógica de PedroTripper/Models/TripperProtocol.swift e confere
contra os pacotes fixos documentados em docs/PROTOCOL.md do projeto
WazeTripper (Apache-2.0): HANDSHAKE_SHOW_PIN termina em 50 A7,
HANDSHAKE_RESUME em 40 45 e PING_FW em 45 D9.

Uso: python3 tools/verify_protocol.py
"""


def crc16(data: bytes) -> int:
    crc = 0xFFFF
    for byte in data:
        crc ^= byte << 8
        for _ in range(8):
            if crc & 0x8000:
                crc = ((crc << 1) ^ 0x1021) & 0xFFFF
            else:
                crc = (crc << 1) & 0xFFFF
    return crc


def packet(payload: list[int]) -> bytes:
    body = bytes(payload[:18]).ljust(18, b"\x00")
    crc = crc16(body)
    return body + bytes([crc >> 8, crc & 0xFF])


def encode_distance(meters: float) -> tuple[int, int]:
    if meters <= 999:
        return round(meters), 1
    return min(65535, round(meters / 100)), 2


def navigation_packet(icon, distance_m, next_icon, bottom, night=False):
    value, unit = encode_distance(distance_m)
    if distance_m <= 10:
        intensity = 0x50
    elif distance_m <= 20:
        intensity = 0x40
    elif distance_m <= 45:
        intensity = 0x30
    elif distance_m <= 70:
        intensity = 0x20
    elif distance_m <= 95:
        intensity = 0x10
    else:
        intensity = 0x00
    intensity += 1 if night else 0
    payload = [
        0x10, 0x11, icon, value >> 8, value & 0xFF, unit, intensity,
        0xFF if next_icon is None else next_icon,
        0xFF, 0xFF, 0x41,
    ] + bottom
    return packet(payload)


def compass_packet(heading_deg, night=False):
    codes = [0x10, 0x50, 0x20, 0x70, 0x40, 0x80, 0x30, 0x60]
    sector = int(((heading_deg % 360) + 22.5) // 45) % 8
    return packet([0x10, 0x11, 0x41, 0, 0, 0, 1 if night else 0,
                   0xFF, 0, 0, 0, 0xFF, 0xFF, 0xFF, codes[sector]])


def hexs(data: bytes) -> str:
    return " ".join(f"{b:02X}" for b in data)


def check(name, got, expected_hex):
    expected = bytes(int(x, 16) for x in expected_hex.split())
    status = "OK " if got == expected else "FALHOU"
    print(f"[{status}] {name}: {hexs(got)}")
    assert got == expected, f"{name}: esperado {expected_hex}"
    assert len(got) == 20


def main():
    # Pacotes fixos documentados (com CRC)
    check("HANDSHAKE_SHOW_PIN", packet([0x21, 0x01]),
          "21 01 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 50 A7")
    check("HANDSHAKE_RESUME", packet([0x21, 0x00]),
          "21 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 40 45")
    check("PING_FW", packet([0x03, 0x00]),
          "03 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 45 D9")

    # PIN ASCII "123456"
    pin = packet([0x20] + list(b"123456"))
    assert pin[1:7] == b"123456" and crc16(pin[:18]) == int.from_bytes(pin[18:], "big")
    print(f"[OK ] PIN 123456: {hexs(pin)}")

    # Codificação de distância
    assert encode_distance(350) == (350, 1)
    assert encode_distance(999) == (999, 1)
    assert encode_distance(22_900) == (229, 2)  # exemplo do PROTOCOL.md
    print("[OK ] encodeDistance: 350m->(350,1), 22.9km->(229,2)")

    # Navegação: virar à direita (0x15) em 350 m, próxima esquerda (0x14),
    # linha inferior = distância total 22,9 km (229, unidade 2), dia.
    nav = navigation_packet(0x15, 350, 0x14, [0x00, 0xE5, 0x02])
    assert nav[:18] == bytes([0x10, 0x11, 0x15, 0x01, 0x5E, 0x01, 0x00,
                              0x14, 0xFF, 0xFF, 0x41, 0x00, 0xE5, 0x02,
                              0, 0, 0, 0])
    assert crc16(nav[:18]) == int.from_bytes(nav[18:], "big")
    print(f"[OK ] NAV direita 350m: {hexs(nav)}")

    # Intensidade perto da manobra + noite
    near = navigation_packet(0x14, 8, None, [0xFF, 0xFF, 0xFF], night=True)
    assert near[6] == 0x51 and near[7] == 0xFF
    print(f"[OK ] NAV esquerda 8m noite: {hexs(near)}")

    # Bússola: setores de 45°
    for heading, code in [(0, 0x10), (45, 0x50), (90, 0x20), (135, 0x70),
                          (180, 0x40), (225, 0x80), (270, 0x30), (315, 0x60),
                          (359, 0x10)]:
        pkt = compass_packet(heading)
        assert pkt[2] == 0x41 and pkt[14] == code, (heading, hexs(pkt))
    print(f"[OK ] Bússola N/NE/E/SE/S/SO/O/NO: {hexs(compass_packet(90))}")

    print("\nTodos os testes do protocolo passaram ✔")


if __name__ == "__main__":
    main()
