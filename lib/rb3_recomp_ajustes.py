#!/usr/bin/env python3
"""Ajustes personales de Rock Band 3 recompilado: lo que en Windows hace su launcher.

Uso: rb3-recomp-ajustes jugadores | midi | microfonos | opciones
     rb3-recomp-ajustes argumentos    imprime, uno por linea, lo que se le pasa al juego

Se instala en /usr/local/bin y lo abre rb3-recomp. Solo guarda en ajustes.json lo que
cambia respecto al rb3.toml que llego con el programa. Las reglas, los nombres y los mapas
de fabrica son los de launcher_ajustes.py y launcher_midi.py, en el repo del juego.
"""

import array
import ctypes
import json
import math
import os
import re
import secrets
import select
import subprocess
import sys
import time
import tomllib
from pathlib import Path

DATOS = Path(os.environ.get("RB3_RECOMP_DATA") or Path.home() / ".local/share/rb3-recomp")
APP = DATOS / "app"
ENTRADAS_ALSA = Path(os.environ.get("RB3_RECOMP_ALSA") or "/proc/asound/seq/clients")

# --- Ajustes ---------------------------------------------------------------------

MICROFONOS = 4
JUGADORES = 4
TECLAS_PRO = 25


def clave_mic(nombre, i):
    """"device" es el del microfono 1, "device_2" el del 2..."""
    return f"microphone.{nombre}" + (f"_{i + 1}" if i else "")


# Valores del juego cuando rb3.toml no dice otra cosa.
DE_FABRICA = {
    "apu.gain": 1.0,
    "hid.mnk_mode": False,
    "hid.midi.enabled": True,
    "hid.midi.device": "",
    "hid.midi.channel": 10,
    "hid.midi.notes": "",
    "hid.midi.min_velocity": 10,
    "hid.midi.hold_ms": 10,
    "hid.midi.separate_cymbals": True,
    "hid.midi.start_combo": True,
    "hid.midi_keys.device": "",
    "hid.midi_keys.channel": 0,
    "hid.midi_keys.first_note": 48,
    "hid.midi_keys.actions": "",
    "hid.midi_keys.sustain_overdrive": True,
    **{clave_mic("device", i): "" for i in range(MICROFONOS)},
    **{clave_mic("gain_db", i): 0 for i in range(MICROFONOS)},
}

RANGOS = {
    "apu.gain": (0.0, 4.0),
    "hid.midi.channel": (0, 16),
    "hid.midi.min_velocity": (1, 127),
    "hid.midi.hold_ms": (5, 100),
    "hid.midi_keys.channel": (0, 16),
    "hid.midi_keys.first_note": (0, 103),
    **{clave_mic("gain_db", i): (-40, 40) for i in range(MICROFONOS)},
}

PIEZAS = {
    "kick": "Bombo", "pedal": "Pedal del hi-hat", "snare": "Tarola", "high_tom": "Tom alto",
    "low_tom": "Tom bajo", "floor_tom": "Tom de piso", "hihat": "Hi-hat", "ride": "Ride",
    "crash": "Crash",
}
BOTONES = {
    "a": "A (aceptar)", "b": "B (regresar)", "x": "X", "y": "Y", "up": "Arriba", "down": "Abajo",
    "left": "Izquierda", "right": "Derecha", "start": "Start", "back": "Back",
    "overdrive": "Overdrive",
}
NOTAS_DE_FABRICA = {
    nota: pieza
    for pieza, notas in (
        ("kick", (33, 35, 36)),
        ("pedal", (23, 44)),
        ("snare", (31, 34, 37, 38, 39, 40)),
        ("high_tom", (48, 50)),
        ("low_tom", (45, 47)),
        ("floor_tom", (41, 43)),
        ("hihat", (22, 26, 42, 46, 54)),
        ("ride", (51, 53, 56, 59)),
        ("crash", (49, 52, 55, 57)),
    )
    for nota in notas
}
ACCIONES_DE_FABRICA = {36: "a", 38: "b", 40: "up", 41: "down", 43: "start", 45: "back"}
MAPAS = {
    "hid.midi.notes": (NOTAS_DE_FABRICA, PIEZAS),
    "hid.midi_keys.actions": (ACCIONES_DE_FABRICA, BOTONES),
}

# El perfil unico de ReXGlue: es el dueno de las partidas que ya existian.
PERFIL_BASE = "B13EBABEBABEBABE"
NOMBRE_BASE = "User"
MAX_NOMBRE = 15  # Bytes en UTF-8, lo que cabe en el juego.
CONTROLES = {
    "auto": "Automatico (lo que sea el control)",
    "guitar": "Guitarra o bajo",
    "drums": "Bateria",
    "gamepad": "Voz (control normal)",
}
CARPETAS_DE_PARTIDAS = {"Vanilla": "user", "Deluxe": "user-deluxe"}


def leer_mapa(texto, fabrica, validos):
    """Aplica cambios como "46=ride,40=none" al mapa de fabrica. Igual que el juego, deja de
    leer en la primera parte que no se entiende."""
    mapa = dict(fabrica)
    for parte in filter(None, (p.strip() for p in texto.split(","))):
        nota, _, nombre = (p.strip() for p in parte.partition("="))
        if not (nota.isascii() and nota.isdigit() and int(nota) < 128
                and (nombre == "none" or nombre in validos)):
            break
        if nombre == "none":
            mapa.pop(int(nota), None)
        else:
            mapa[int(nota)] = nombre
    return mapa


def escribir_mapa(mapa, fabrica):
    return ",".join(f"{n}={mapa.get(n, 'none')}" for n in sorted(mapa.keys() | fabrica.keys())
                    if mapa.get(n) != fabrica.get(n))


def valido(clave, valor):
    """El valor ya normalizado, o None si no es del tipo que pide el ajuste."""
    fabrica = DE_FABRICA[clave]
    if isinstance(fabrica, float) and type(valor) is int:
        valor = float(valor)
    if type(valor) is not type(fabrica):
        return None
    if isinstance(valor, str) and not (valor.isprintable() or clave in MAPAS):
        return None  # Un salto de linea partiria el argumento en dos.
    if clave in RANGOS:
        minimo, maximo = RANGOS[clave]
        valor = min(max(valor, minimo), maximo)
    if clave in MAPAS:
        notas, validos = MAPAS[clave]
        valor = escribir_mapa(leer_mapa(valor, notas, validos), notas)
    return valor


def revisar_nombre(nombre):
    """El nombre sin espacios de mas. Si no sirve, ValueError con el motivo."""
    if not isinstance(nombre, str) or not nombre.strip():
        raise ValueError("Escribe un nombre.")
    nombre = " ".join(nombre.split())
    if not all(c.isalnum() or c in " -_.!" for c in nombre):
        raise ValueError("Usa solo letras, numeros, espacios y los signos - _ . !")
    if len(nombre.encode("utf-8")) > MAX_NOMBRE:
        raise ValueError(f"El nombre es muy largo: caben {MAX_NOMBRE} letras, y las que llevan "
                         "acento cuentan doble.")
    return nombre


def es_id(valor):
    # El juego rechaza los identificadores con alguno de los bits de 0x00C0...
    return bool(re.fullmatch(r"[0-9A-F]{16}", valor)) and int(valor, 16) >> 54 & 3 == 0


def valores_base(rb3_toml):
    base = dict(DE_FABRICA)
    try:
        datos = tomllib.loads(rb3_toml.read_text(encoding="utf-8-sig"))
    except (OSError, ValueError):
        return base
    for clave in base:
        valor = datos
        for parte in clave.split("."):
            valor = valor.get(parte) if isinstance(valor, dict) else None
        if valor is not None and (valor := valido(clave, valor)) is not None:
            base[clave] = valor
    return base


class Ajustes:
    def __init__(self, datos=DATOS):
        self.datos = Path(datos)
        self.archivo = self.datos / "ajustes.json"
        self.base = valores_base(self.datos / "app" / "rb3.toml")
        self.cambios = {}
        self.perfiles = {PERFIL_BASE: NOMBRE_BASE}  # Identificador: nombre.
        self.jugadores = [{"perfil": "", "control": "auto"} for _ in range(JUGADORES)]
        self.jugadores[0]["perfil"] = PERFIL_BASE
        self._cargar()

    def _cargar(self):
        try:
            datos = json.loads(self.archivo.read_text(encoding="utf-8-sig"))
        except FileNotFoundError:
            return
        except (OSError, ValueError) as e:
            # Se aparta en vez de perderse con el siguiente guardado: ahi estan los perfiles.
            print(f"rb3-recomp: no se pudo leer {self.archivo}: {e}", file=sys.stderr)
            try:
                os.replace(self.archivo, self.archivo.with_suffix(".danado.json"))
            except OSError:
                pass
            return
        if not isinstance(datos, dict):
            return
        opciones, perfiles, jugadores = (datos.get(k) for k in ("opciones", "perfiles", "jugadores"))
        for clave, valor in opciones.items() if isinstance(opciones, dict) else ():
            if clave in DE_FABRICA and valido(clave, valor) is not None:
                self.cambios[clave] = valido(clave, valor)
        for id_, nombre in perfiles.items() if isinstance(perfiles, dict) else ():
            if es_id(id_):
                try:
                    self.perfiles[id_] = revisar_nombre(nombre)
                except ValueError:
                    self.perfiles[id_] = "Perfil"  # Mejor un nombre generico que perder la partida.
        for i, jugador in enumerate(jugadores[:JUGADORES] if isinstance(jugadores, list) else ()):
            if not isinstance(jugador, dict):
                continue
            control, perfil = jugador.get("control"), jugador.get("perfil")
            if isinstance(control, str) and control in CONTROLES:
                self.jugadores[i]["control"] = control
            if isinstance(perfil, str) and (not perfil or perfil in self.perfiles):
                self.elegir_perfil(i, perfil)

    def guardar(self):
        datos = {"opciones": self.cambios, "perfiles": self.perfiles, "jugadores": self.jugadores}
        self.datos.mkdir(parents=True, exist_ok=True)
        temporal = self.archivo.with_suffix(".tmp")
        with open(temporal, "w", encoding="utf-8", newline="\n") as f:
            f.write(json.dumps(datos, ensure_ascii=False, indent=2) + "\n")
            f.flush()
            os.fsync(f.fileno())  # Un kiosko se apaga muchas veces desde el interruptor.
        os.replace(temporal, self.archivo)

    def valor(self, clave):
        return self.cambios.get(clave, self.base[clave])

    def poner(self, clave, valor):
        valor = valido(clave, valor)
        if valor is None:
            raise ValueError(f"Valor invalido para {clave}.")
        if valor == self.base[clave]:
            self.cambios.pop(clave, None)
        else:
            self.cambios[clave] = valor

    def mapa(self, clave):
        return leer_mapa(self.valor(clave), *MAPAS[clave])

    def poner_nota(self, clave, nota, nombre):
        """Con nombre None, la nota se ignora."""
        mapa = self.mapa(clave)
        if nombre is None:
            mapa.pop(nota, None)
        else:
            mapa[nota] = nombre
        self.poner(clave, escribir_mapa(mapa, MAPAS[clave][0]))

    def argumentos(self):
        lista = []
        for clave, valor in sorted(self.cambios.items()):
            if isinstance(valor, bool):
                valor = str(valor).lower()
            elif isinstance(valor, float):
                valor = f"{valor:g}"
            lista.append(f"--{clave}={valor}")
        for i, jugador in enumerate(self.jugadores):
            perfil, prefijo = jugador["perfil"], f"--players.p{i + 1}_"
            if perfil and (i, perfil) != (0, PERFIL_BASE):
                lista.append(f"{prefijo}xuid={perfil}")
            if perfil and (i, self.perfiles[perfil]) != (0, NOMBRE_BASE):
                lista.append(f"{prefijo}name={self.perfiles[perfil]}")
            if jugador["control"] != "auto":
                lista.append(f"{prefijo}controller={jugador['control']}")
        return lista

    def _nombre_libre(self, nombre, id_=None):
        nombre = revisar_nombre(nombre)
        if any(n.casefold() == nombre.casefold() for i, n in self.perfiles.items() if i != id_):
            raise ValueError("Ya hay un perfil con ese nombre.")
        return nombre

    def crear_perfil(self, nombre):
        nombre = self._nombre_libre(nombre)
        while True:
            id_ = "B13E" + secrets.token_hex(6).upper()
            if id_ not in self.perfiles and not self.partidas(id_):
                self.perfiles[id_] = nombre
                return id_

    def renombrar_perfil(self, id_, nombre):
        self.perfiles[id_] = self._nombre_libre(nombre, id_)

    def quitar_perfil(self, id_):
        """Lo saca de la lista. Sus partidas no se tocan."""
        if id_ == PERFIL_BASE:
            raise ValueError("Este perfil no se puede quitar.")
        for i, jugador in enumerate(self.jugadores):
            if jugador["perfil"] == id_:
                jugador["perfil"] = ""
                if i == 0:
                    self.elegir_perfil(0, PERFIL_BASE)
        del self.perfiles[id_]

    def elegir_perfil(self, i, id_):
        """Dos jugadores no pueden usar el mismo perfil: si otro lo tenia, se intercambian. El
        jugador 1 siempre tiene uno; sin el, el juego no guardaria nada."""
        if not id_ and i == 0:
            return
        anterior = self.jugadores[i]["perfil"]
        for otro in self.jugadores:
            if id_ and otro is not self.jugadores[i] and otro["perfil"] == id_:
                otro["perfil"] = anterior
        self.jugadores[i]["perfil"] = id_

    def partidas(self, id_):
        """Las versiones del juego en las que este perfil ya tiene partida."""
        return [v for v, carpeta in CARPETAS_DE_PARTIDAS.items()
                if (self.datos / carpeta / id_ / "45410914/00000001/band3/save.dat").is_file()]


# --- Pantalla y teclado ----------------------------------------------------------


def leer_linea(pregunta=""):
    """Lee sin adelantarse, para poder alternar con select() entre el teclado y el MIDI."""
    print(pregunta, end="", flush=True)
    datos = bytearray()
    while (byte := os.read(0, 1)) != b"\n":
        if not byte:
            raise EOFError
        datos += byte
    return datos.decode("utf-8", "replace").strip()


def limpiar():
    print("\033[H\033[2J" if sys.stdout.isatty() else "", end="")


def pausa(texto=""):
    if texto:
        print(f"\n{texto}")
    leer_linea("\nPresiona Enter para continuar...")


def menu(titulo, opciones, notas=(), salir="Enter para volver"):
    """Muestra opciones numeradas. Devuelve la posicion elegida, o None con Enter."""
    while True:
        limpiar()
        print(titulo)
        print("=" * len(titulo) + "\n")
        for i, opcion in enumerate(opciones):
            print(f"{i + 1}) {opcion}")
        print()
        for nota in notas:
            print(nota)
        if notas:
            print()
        respuesta = leer_linea(f"Elige una opcion ({salir}): ")
        if not respuesta:
            return None
        if respuesta.isascii() and respuesta.isdigit() and 1 <= int(respuesta) <= len(opciones):
            return int(respuesta) - 1
        print("Opcion invalida.")
        time.sleep(0.7)


def pedir_numero(conf, clave, pregunta, factor=1):
    minimo, maximo = RANGOS[clave]
    if factor != 1:
        minimo, maximo = 0, 100
    respuesta = leer_linea(f"\n{pregunta} ({minimo} a {maximo}, Enter para no cambiar): ")
    if not respuesta:
        return
    try:
        numero = int(respuesta)
    except ValueError:
        numero = None
    if numero is None or not minimo <= numero <= maximo:
        pausa("Numero invalido; no se cambio nada.")
        return
    conf.poner(clave, numero if factor == 1 else numero / factor)
    conf.guardar()


def si_no(valor):
    return "si" if valor else "no"


# --- Jugadores y perfiles --------------------------------------------------------


def nombre_de_perfil(conf, id_):
    return conf.perfiles[id_] if id_ else "sin perfil (no guarda)"


def pedir_nombre(pregunta, aplicar):
    """Vuelve a preguntar hasta que el nombre sirva o se deje vacio."""
    while nombre := leer_linea(f"\n{pregunta} (Enter para cancelar): "):
        try:
            aplicar(nombre)
            return
        except ValueError as e:
            print(e)


def elegir_de_la_lista(conf, titulo, ids, notas=()):
    opciones = [f"{conf.perfiles[i]} (partidas: {' y '.join(conf.partidas(i)) or 'ninguna'})" for i in ids]
    n = menu(titulo, opciones, notas, "Enter para cancelar")
    return None if n is None else ids[n]


def configurar_jugador(conf, i):
    jugador, ids = conf.jugadores[i], list(conf.perfiles)
    if i:
        ids.append("")
    n = menu(f"Perfil del jugador {i + 1}", [nombre_de_perfil(conf, id_) for id_ in ids],
             [f"Ahora: {nombre_de_perfil(conf, jugador['perfil'])}",
              "Si otro jugador ya usa ese perfil, se intercambian."], "Enter para no cambiar")
    if n is not None:
        conf.elegir_perfil(i, ids[n])
        conf.guardar()
    n = menu(f"Tipo de control del jugador {i + 1}", list(CONTROLES.values()),
             [f"Ahora: {CONTROLES[jugador['control']]}",
              "Hace que el juego vea un control normal como instrumento. Los instrumentos",
              "que ya reconoce no cambian."], "Enter para no cambiar")
    if n is not None:
        jugador["control"] = list(CONTROLES)[n]
        conf.guardar()


def seccion_jugadores(conf):
    while True:
        opciones = [f"Jugador {i + 1}: {nombre_de_perfil(conf, j['perfil'])} - {CONTROLES[j['control']]}"
                    for i, j in enumerate(conf.jugadores)]
        n = menu("Jugadores y perfiles", [*opciones, "Crear perfil", "Renombrar perfil", "Quitar perfil"],
                 ["Perfiles: " + ", ".join(conf.perfiles.values()),
                  "El jugador 1 es el primer control conectado. Cada perfil tiene su propia",
                  "partida en Vanilla y en Deluxe."])
        if n is None:
            return
        if n < JUGADORES:
            configurar_jugador(conf, n)
        elif n == JUGADORES:
            pedir_nombre("Nombre del perfil nuevo", conf.crear_perfil)
        elif n == JUGADORES + 1:
            id_ = elegir_de_la_lista(conf, "Renombrar perfil", list(conf.perfiles),
                                     ["Cambiar el nombre no afecta la partida."])
            if id_:
                pedir_nombre(f"Nombre nuevo para {conf.perfiles[id_]}",
                             lambda nombre, id_=id_: conf.renombrar_perfil(id_, nombre))
        else:
            quitar_perfil(conf)
        conf.guardar()


def quitar_perfil(conf):
    ids = [i for i in conf.perfiles if i != PERFIL_BASE]
    if not ids:
        pausa("No hay perfiles que se puedan quitar: el original siempre se conserva.")
        return
    id_ = elegir_de_la_lista(conf, "Quitar perfil", ids,
                             [f"{conf.perfiles[PERFIL_BASE]} es el perfil original y no se puede quitar."])
    if not id_:
        return
    carpetas = [str(conf.datos / CARPETAS_DE_PARTIDAS[v] / id_) for v in conf.partidas(id_)]
    if carpetas:
        print("\nSus partidas no se borran, pero ya no apareceran. Quedan en:")
        print("\n".join(f"  {c}" for c in carpetas))
    if leer_linea(f"\nEscribe SI para quitar {conf.perfiles[id_]}: ").upper() == "SI":
        conf.quitar_perfil(id_)


# --- MIDI ------------------------------------------------------------------------


def minusculas(texto):
    """Como el juego: solo pasa a minusculas las letras sin acento."""
    return re.sub("[A-Z]", lambda m: m[0].lower(), texto)


def entradas_midi():
    """[(direccion, nombre)] con los mismos nombres y el mismo orden que arma el juego."""
    try:
        texto = ENTRADAS_ALSA.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return []
    lista, cliente, numero = [], "", 0
    for linea in texto.splitlines():
        if m := re.match(r'Client\s+(\d+) : "(.*)" \[', linea):
            numero, cliente = int(m[1]), m[2]
        # R: se puede leer. "-" al final de los permisos: es interno de otro programa.
        elif m := re.match(r'\s+Port\s+(\d+) : "(.*)" \((R..)(.)\)', linea):
            if numero == 0 or cliente == "Midi Through" or cliente.startswith("PipeWire"):
                continue
            if m[3][2] == "-":
                continue
            nombre = m[2] if cliente in m[2] else f"{cliente} {m[2]}"
            lista.append((f"{numero}:{m[1]}", nombre))
    return lista


def repartir_midi(conf, entradas):
    """Que entrada toca a cada instrumento: {"bateria": (direccion, nombre), "teclado": ...}."""
    bateria, teclado = (minusculas(conf.valor(f"{s}.device")) for s in ("hid.midi", "hid.midi_keys"))
    elegidas = {}
    for entrada in entradas:
        nombre = minusculas(entrada[1])
        if teclado and teclado in nombre:
            elegidas.setdefault("teclado", entrada)
        elif conf.valor("hid.midi.enabled") and bateria in nombre:
            elegidas.setdefault("bateria", entrada)
    return elegidas


def nombre_de_nota(nota):
    nombres = ("do", "do#", "re", "re#", "mi", "fa", "fa#", "sol", "sol#", "la", "la#", "si")
    return f"{nota} ({nombres[nota % 12]})"


def leer_evento(linea):
    """(es nota, canal, nota o control, fuerza) de una linea de aseqdump, o None. Los canales de
    aseqdump empiezan en 0."""
    if m := re.search(r"Note on\s+(\d+), note (\d+), velocity (\d+)", linea):
        return (True, int(m[1]) + 1, int(m[2]), int(m[3])) if int(m[3]) else None
    if m := re.search(r"Control change\s+(\d+), controller (\d+), value\s+(\d+)", linea):
        return False, int(m[1]) + 1, int(m[2]), int(m[3])
    return None


def interpretar(conf, instrumento, evento):
    """(texto, nota) de lo que hara el juego. La nota es None si se ignora o es el sustain; todo
    es None si el evento no es un golpe ni una tecla."""
    es_nota, canal, dato, fuerza = evento
    bateria = instrumento == "bateria"
    if not es_nota and (bateria or dato != 64 or fuerza < 64):
        return None
    esperado = conf.valor("hid.midi.channel" if bateria else "hid.midi_keys.channel")
    if esperado and canal != esperado:
        return f"se ignora: llego por el canal {canal} y esta configurado el {esperado}", None
    if not es_nota:
        hace = "overdrive" if conf.valor("hid.midi_keys.sustain_overdrive") else "no hace nada"
        return f"pedal de sustain: {hace}", None
    if bateria:
        minimo = conf.valor("hid.midi.min_velocity")
        if fuerza < minimo:
            return f"se ignora: golpe de fuerza {fuerza}, menor que el minimo ({minimo})", None
        pieza = PIEZAS.get(conf.mapa("hid.midi.notes").get(dato), "sin pieza asignada")
        return f"nota {dato}, fuerza {fuerza}: {pieza}", dato
    tecla = dato - conf.valor("hid.midi_keys.first_note")
    if 0 <= tecla < TECLAS_PRO:
        que = f"tecla {tecla + 1} de {TECLAS_PRO} de Pro Keys"
    else:
        que = BOTONES.get(conf.mapa("hid.midi_keys.actions").get(dato), "tecla sin funcion")
    return f"nota {nombre_de_nota(dato)}, fuerza {fuerza}: {que}", dato


class Escucha:
    """Lee con aseqdump las entradas elegidas, sin quitarselas a otros programas."""

    def __init__(self, conf, instrumentos):
        elegidas = repartir_midi(conf, entradas_midi())
        self.procesos, self.pendiente = {}, {}
        for inst in instrumentos:
            if inst in elegidas:
                try:
                    p = subprocess.Popen(["aseqdump", "-p", elegidas[inst][0]], stdin=subprocess.DEVNULL,
                                         stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
                except OSError as e:
                    print(f"No se pudo escuchar el MIDI: {e}")
                    break
                self.procesos[p.stdout.fileno()] = (inst, p)

    def __enter__(self):
        return self

    def __exit__(self, *_):
        for _, p in self.procesos.values():
            p.terminate()
            p.wait()
            p.stdout.close()

    def esperar(self):
        """Lo siguiente que pase: ("teclado de la PC", linea) o (instrumento, evento)."""
        while True:
            listos, _, _ = select.select([0, *self.procesos], [], [])
            for fd in listos:
                if fd == 0:
                    continue
                inst, proceso = self.procesos[fd]
                datos = os.read(fd, 4096)
                if not datos:
                    print(f"Se perdio la conexion con {'la bateria' if inst == 'bateria' else 'el teclado'}.")
                    proceso.wait()
                    proceso.stdout.close()
                    del self.procesos[fd]
                    continue
                *lineas, resto = (self.pendiente.get(fd, b"") + datos).split(b"\n")
                self.pendiente[fd] = resto
                eventos = [e for l in lineas if (e := leer_evento(l.decode("utf-8", "replace")))]
                if eventos:
                    return inst, eventos
            if 0 in listos:
                return None, leer_linea()


def aprender(conf, instrumento, que):
    """La nota que se toque o se escriba, o None si se cancela."""
    print(f"\n{que}. Tambien puedes escribir el numero de nota. Enter para cancelar.")
    with Escucha(conf, [instrumento]) as escucha:
        if not escucha.procesos:
            print("(El instrumento no esta conectado: solo se puede escribir el numero.)")
        while True:
            inst, dato = escucha.esperar()
            if inst is None:
                if not dato:
                    return None
                if dato.isascii() and dato.isdigit() and int(dato) < 128:
                    return int(dato)
                print("Escribe un numero de 0 a 127.")
                continue
            for evento in dato:
                if resultado := interpretar(conf, instrumento, evento):
                    if resultado[1] is not None:
                        return resultado[1]
                    print(resultado[0][0].upper() + resultado[0][1:])


def probar_midi(conf):
    limpiar()
    print("Prueba en vivo\n==============\n\nToca el instrumento para ver que hara el juego. Enter para volver.\n")
    with Escucha(conf, ["bateria", "teclado"]) as escucha:
        if not escucha.procesos:
            pausa("No hay ningun instrumento MIDI conectado y elegido.")
            return
        while True:
            inst, dato = escucha.esperar()
            if inst is None:
                return
            for evento in dato:
                if resultado := interpretar(conf, inst, evento):
                    print(f"{inst.capitalize()}: {resultado[0]}")


def elegir_entrada(conf, instrumento):
    bateria = instrumento == "bateria"
    nombres = list(dict.fromkeys(nombre for _, nombre in entradas_midi()))
    fijas = ["Automatica (la primera libre)", "Ninguna"] if bateria else ["Ninguno"]
    n = menu("Entrada de la bateria" if bateria else "Entrada del teclado", fijas + nombres,
             [] if nombres else ["No hay ninguna entrada MIDI conectada. Conecta el instrumento y",
                                 "vuelve a entrar aqui."], "Enter para no cambiar")
    if n is None:
        return
    nombre = nombres[n - len(fijas)] if n >= len(fijas) else ""
    if bateria:
        conf.poner("hid.midi.enabled", n != 1)
    clave, otra = "hid.midi.device", "hid.midi_keys.device"
    if not bateria:
        clave, otra = otra, clave
    conf.poner(clave, nombre)
    # El juego le da al teclado toda entrada cuyo nombre coincida.
    de_bateria, de_teclado = (minusculas(conf.valor(f"{s}.device")) for s in ("hid.midi", "hid.midi_keys"))
    if de_bateria and de_teclado and de_teclado in de_bateria:
        conf.poner(otra, "")
        pausa(f"Esa entrada ya no se usa como {'teclado' if bateria else 'bateria'}.")
    conf.guardar()


def editar_mapa(conf, instrumento):
    bateria = instrumento == "bateria"
    clave = "hid.midi.notes" if bateria else "hid.midi_keys.actions"
    fabrica, nombres = MAPAS[clave]
    texto = str if bateria else nombre_de_nota
    aviso = ""
    while True:
        mapa = conf.mapa(clave)
        opciones = [f"{nombre}: {', '.join(texto(n) for n, v in sorted(mapa.items()) if v == id_) or '-'}"
                    for id_, nombre in nombres.items()]
        fuera = sorted(fabrica.keys() - mapa.keys())
        notas = [f"Notas ignoradas: {', '.join(map(str, fuera))}"] if fuera else []
        n = menu("Piezas de la bateria" if bateria else "Botones del teclado",
                 [*opciones, "Ignorar una nota"], notas + ([aviso] if aviso else []))
        if n is None:
            return
        nombre = list(nombres)[n] if n < len(nombres) else None
        gesto = "Golpea el pad" if bateria else "Toca la tecla"
        nota = aprender(conf, instrumento, f"{gesto} para {nombres[nombre]}" if nombre else
                        f"{gesto} que se va a ignorar")
        if nota is None:
            aviso = ""
            continue
        conf.poner_nota(clave, nota, nombre)
        conf.guardar()
        aviso = f"Listo: nota {texto(nota)}, {nombres[nombre] if nombre else 'se ignora'}."
        primera = conf.valor("hid.midi_keys.first_note")
        if nombre and not bateria and primera <= nota < primera + TECLAS_PRO:
            aviso += " Ojo: esta dentro de las 25 de Pro Keys y no hara de boton."


def primera_tecla(conf):
    nota = aprender(conf, "teclado", "Toca la tecla que sera la primera de las 25 de Pro Keys")
    if nota is None:
        return
    conf.poner("hid.midi_keys.first_note", nota)
    conf.guardar()
    usada = conf.valor("hid.midi_keys.first_note")
    texto = f"Listo: Pro Keys va de la nota {nombre_de_nota(usada)} a la {nombre_de_nota(usada + TECLAS_PRO - 1)}."
    if any(usada <= n < usada + TECLAS_PRO for n in conf.mapa("hid.midi_keys.actions")):
        texto += "\nAlgunos botones quedaron dentro de esas teclas: asignalos a otras."
    pausa(texto)


AVANZADOS = (
    ("hid.midi.channel", "Bateria: canal MIDI, 0 para todos"),
    ("hid.midi.min_velocity", "Bateria: golpe minimo"),
    ("hid.midi.hold_ms", "Bateria: duracion del golpe en milisegundos"),
    ("hid.midi.separate_cymbals", "Bateria: mandar los platillos por separado"),
    ("hid.midi.start_combo", "Bateria: Start con el pedal del hi-hat 3 veces y tarola"),
    ("hid.midi_keys.channel", "Teclado: canal MIDI, 0 para todos"),
    ("hid.midi_keys.sustain_overdrive", "Teclado: el pedal de sustain activa el overdrive"),
)


def midi_avanzado(conf):
    while True:
        valores = [conf.valor(c) for c, _ in AVANZADOS]
        n = menu("Ajustes avanzados de MIDI",
                 [f"{texto}: {si_no(v) if isinstance(v, bool) else v}"
                  for (_, texto), v in zip(AVANZADOS, valores)] + ["Volver a los valores de fabrica"],
                 ["Si un pad se dispara solo, sube el golpe minimo."])
        if n is None:
            return
        if n == len(AVANZADOS):
            if leer_linea("\nSe restablecen piezas, botones y estos ajustes; las entradas elegidas se\n"
                          "conservan. Escribe SI para continuar: ").upper() == "SI":
                for clave, valor in DE_FABRICA.items():
                    if clave.startswith("hid.midi") and not clave.endswith((".device", ".enabled")):
                        conf.poner(clave, valor)
                conf.guardar()
        elif isinstance(valores[n], bool):
            conf.poner(AVANZADOS[n][0], not valores[n])
            conf.guardar()
        else:
            pedir_numero(conf, *AVANZADOS[n])


def seccion_midi(conf):
    while True:
        entradas = entradas_midi()
        elegidas = repartir_midi(conf, entradas)

        def estado(inst, sin_elegir):
            if inst in elegidas:
                return f"{elegidas[inst][1]} (conectado)"
            pedido = conf.valor("hid.midi.device" if inst == "bateria" else "hid.midi_keys.device")
            if inst == "bateria" and not conf.valor("hid.midi.enabled"):
                return "no se usa"
            return f"{pedido} (no conectado)" if pedido else sin_elegir

        n = menu("Instrumentos MIDI", [
            f"Bateria: {estado('bateria', 'automatica, sin conectar')}",
            f"Teclado: {estado('teclado', 'no se usa')}",
            "Piezas de la bateria", "Botones del teclado", "Primera tecla de Pro Keys",
            "Probar en vivo", "Ajustes avanzados"])
        if n is None:
            return
        (lambda: elegir_entrada(conf, "bateria"), lambda: elegir_entrada(conf, "teclado"),
         lambda: editar_mapa(conf, "bateria"), lambda: editar_mapa(conf, "teclado"),
         lambda: primera_tecla(conf), lambda: probar_midi(conf), lambda: midi_avanzado(conf))[n]()


# --- Microfonos ------------------------------------------------------------------

PREDETERMINADO = "default"
SILENCIO = -96.0


class Formato(ctypes.Structure):
    _fields_ = [("formato", ctypes.c_int), ("canales", ctypes.c_int), ("frecuencia", ctypes.c_int)]


class SDL:
    """La misma SDL que usa el juego, para que los nombres y el nivel coincidan."""

    AUDIO = 0x10
    GRABACION_PREDETERMINADA = 0xFFFFFFFE
    S16 = 0x8010

    def __init__(self, biblioteca=None):
        """OSError si el juego no esta instalado o no hay audio."""
        # Sin esto SDL se queda con Ctrl+C.
        os.environ["SDL_NO_SIGNAL_HANDLERS"] = "1"
        self.s = s = ctypes.CDLL(str(biblioteca or APP / "libSDL3.so.0"))
        puntero, entero, id_ = ctypes.c_void_p, ctypes.c_int, ctypes.c_uint32
        for nombre, resultado, argumentos in (
                ("InitSubSystem", ctypes.c_bool, [id_]),
                ("QuitSubSystem", None, [id_]),
                ("GetError", ctypes.c_char_p, []),
                ("free", None, [puntero]),
                ("GetAudioRecordingDevices", ctypes.POINTER(id_), [ctypes.POINTER(entero)]),
                ("GetAudioDeviceName", ctypes.c_char_p, [id_]),
                ("OpenAudioDeviceStream", puntero, [id_, ctypes.POINTER(Formato), puntero, puntero]),
                ("ResumeAudioStreamDevice", ctypes.c_bool, [puntero]),
                ("GetAudioStreamData", entero, [puntero, puntero, entero]),
                ("DestroyAudioStream", None, [puntero])):
            funcion = getattr(s, "SDL_" + nombre)
            funcion.restype, funcion.argtypes = resultado, argumentos
        if not s.SDL_InitSubSystem(self.AUDIO):
            raise OSError(s.SDL_GetError().decode("utf-8", "replace"))

    def __enter__(self):
        return self

    def __exit__(self, *_):
        self.s.SDL_QuitSubSystem(self.AUDIO)

    def _nombre(self, id_):
        return (self.s.SDL_GetAudioDeviceName(id_) or b"").decode("utf-8", "replace")

    def dispositivos(self):
        """[(identificador, nombre)] y el nombre del predeterminado."""
        cuantos = ctypes.c_int()
        ids = self.s.SDL_GetAudioRecordingDevices(ctypes.byref(cuantos))
        if not ids:
            return [], ""
        lista = [(ids[i], self._nombre(ids[i])) for i in range(cuantos.value)]
        self.s.SDL_free(ids)
        return lista, self._nombre(self.GRABACION_PREDETERMINADA)

    def abrir(self, id_):
        """Empieza a grabar. None si no se pudo."""
        formato = Formato(self.S16, 1, 48000)
        flujo = self.s.SDL_OpenAudioDeviceStream(id_, ctypes.byref(formato), None, None)
        if flujo and not self.s.SDL_ResumeAudioStreamDevice(flujo):
            self.cerrar(flujo)
            return None
        return flujo

    def pico(self, flujo):
        """La muestra mas alta desde la ultima vez, o None si no ha llegado sonido."""
        maximo, datos = None, ctypes.create_string_buffer(8192)
        while (n := self.s.SDL_GetAudioStreamData(flujo, datos, len(datos))) > 0:
            muestras = array.array("h", datos.raw[:n])
            maximo = max(maximo or 0, max(muestras), -min(muestras))
        return maximo

    def cerrar(self, flujo):
        self.s.SDL_DestroyAudioStream(flujo)


def decibeles(n):
    return f"{n:+d} dB" if n else "0 dB"


def repartir_microfonos(nombres, pedidos, predeterminado=""):
    """Que dispositivo toca a cada microfono: {numero: posicion}. Nunca el mismo a dos."""
    pedidos = [minusculas(p) for p in pedidos]
    elegidos = {}

    def repartir(de_fabrica, coincide):
        for i, pedido in enumerate(pedidos):
            if not pedido or i in elegidos or (pedido == PREDETERMINADO) != de_fabrica:
                continue
            for d, nombre in enumerate(nombres):
                if d not in elegidos.values() and coincide(pedido, nombre):
                    elegidos[i] = d
                    break

    repartir(False, lambda pedido, nombre: pedido == minusculas(nombre))
    repartir(False, lambda pedido, nombre: pedido in minusculas(nombre))
    repartir(True, lambda _, nombre: nombre == predeterminado)
    return elegidos


def lista_de_microfonos():
    """(nombres, nombre del predeterminado, error)."""
    try:
        with SDL() as sdl:
            dispositivos, predeterminado = sdl.dispositivos()
            return [nombre for _, nombre in dispositivos], predeterminado, ""
    except (OSError, AttributeError) as e:
        falta = not (APP / "libSDL3.so.0").exists()
        return [], "", "para verlos hace falta el juego recompilado" if falta else str(e)


def configurar_microfono(conf, i, nombres):
    distintos = list(dict.fromkeys(n for n in nombres if n))
    clave = clave_mic("device", i)
    n = menu(f"Microfono {i + 1}", ["Ninguno", "El predeterminado del sistema", *distintos],
             [f"Ahora: {conf.valor(clave) or 'ninguno'}"], "Enter para no cambiar")
    if n is not None:
        conf.poner(clave, ["", PREDETERMINADO, *distintos][n])
        conf.guardar()
    if conf.valor(clave):
        clave = clave_mic("gain_db", i)
        print(f"\nVolumen actual: {decibeles(conf.valor(clave))}. Bajalo si la linea del tono brinca; subelo "
              "si el juego no te oye.")
        pedir_numero(conf, clave, "Volumen en decibeles")


def probar_microfonos(conf):
    limpiar()
    print("Nivel de los microfonos\n=======================\n\nHabla en cada uno para reconocerlo. Enter para volver.\n")
    pedidos = [conf.valor(clave_mic("device", i)) for i in range(MICROFONOS)]
    try:
        sdl = SDL()
    except (OSError, AttributeError) as e:
        pausa(f"No se pudo iniciar el audio: {e}")
        return
    with sdl:
        dispositivos, predeterminado = sdl.dispositivos()
        elegidos = repartir_microfonos([n for _, n in dispositivos], pedidos, predeterminado)
        flujos = {}
        for i, d in sorted(elegidos.items()):
            flujo = sdl.abrir(dispositivos[d][0])
            print(f"Microfono {i + 1}: {dispositivos[d][1]}" + ("" if flujo else " (no se pudo abrir)"))
            if flujo:
                flujos[i] = flujo
        if not flujos:
            pausa("No hay ningun microfono elegido y conectado.")
            return
        print()
        niveles = dict.fromkeys(flujos, SILENCIO)
        while not select.select([0], [], [], 0.1)[0]:
            partes = []
            for i, flujo in flujos.items():
                pico = sdl.pico(flujo)
                nivel = 20 * math.log10(pico / 32768) if pico else SILENCIO
                # Sube de inmediato y baja poco a poco, para que se alcance a leer.
                niveles[i] = max(nivel, niveles[i] - 3, SILENCIO)
                final = niveles[i] + conf.valor(clave_mic("gain_db", i))
                partes.append(f"{i + 1}: " + ("SATURA" if final >= -0.5 else f"{final:4.0f} dB"))
            print("\r\033[K" + "   ".join(partes), end="", flush=True)
        for flujo in flujos.values():
            sdl.cerrar(flujo)
        leer_linea()


def seccion_microfonos(conf):
    while True:
        nombres, predeterminado, error = lista_de_microfonos()
        pedidos = [conf.valor(clave_mic("device", i)) for i in range(MICROFONOS)]
        elegidos = repartir_microfonos(nombres, pedidos, predeterminado)
        opciones = []
        for i, pedido in enumerate(pedidos):
            texto = "ninguno"
            if pedido:
                texto = nombres[elegidos[i]] if i in elegidos else pedido
                if minusculas(pedido) == PREDETERMINADO:
                    texto = f"el predeterminado ({nombres[elegidos[i]]})" if i in elegidos else "el predeterminado"
                texto += f", {decibeles(conf.valor(clave_mic('gain_db', i)))}"
                if i not in elegidos and not error:
                    texto += " (no conectado, o ya lo usa otro)"
            opciones.append(f"Microfono {i + 1}: {texto}")
        notas = ["Para cantar basta el microfono 1; los demas son para las armonias."]
        if error:
            notas.append(f"No se pudieron leer los microfonos: {error}.")
        elif not nombres:
            notas.append("No hay ningun microfono conectado.")
        n = menu("Microfonos", [*opciones, "Probar el nivel"], notas)
        if n is None:
            return
        if n < MICROFONOS:
            configurar_microfono(conf, n, nombres)
        else:
            probar_microfonos(conf)


# --- Volumen y teclado de la PC --------------------------------------------------


def seccion_opciones(conf):
    while True:
        n = menu("Volumen y teclado", [
            f"Volumen del juego: {round(conf.valor('apu.gain') * 100)} %",
            f"Usar el teclado de la PC como control: {si_no(conf.valor('hid.mnk_mode'))}"],
            ["Teclado: Espacio = A, Retroceso = B, L = X, P = Y, Enter = Start, flechas = cruceta."])
        if n is None:
            return
        if n == 0:
            pedir_numero(conf, "apu.gain", "Volumen en porcentaje", 100)
        else:
            conf.poner("hid.mnk_mode", not conf.valor("hid.mnk_mode"))
            conf.guardar()


SECCIONES = {
    "jugadores": seccion_jugadores,
    "midi": seccion_midi,
    "microfonos": seccion_microfonos,
    "opciones": seccion_opciones,
}


def main():
    orden = sys.argv[1] if len(sys.argv) == 2 else ""
    if orden == "argumentos":
        for argumento in Ajustes().argumentos():
            print(argumento)
        return 0
    if orden not in SECCIONES:
        print(f"Uso: rb3-recomp-ajustes {' | '.join(SECCIONES)} | argumentos", file=sys.stderr)
        return 2
    try:
        SECCIONES[orden](Ajustes())
    except (EOFError, KeyboardInterrupt):
        print()
    except OSError as e:
        print(f"rb3-recomp: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
