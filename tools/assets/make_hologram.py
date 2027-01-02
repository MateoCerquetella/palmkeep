"""The shader of everything that's made of light (who you're up against on the brief, the robots under a card you're dragging), written
out as a material RealityKit can load:

    python3 tools/assets/make_hologram.py        # -> Palmkeep/Resources/Hologram.usda

`look()` is the whole picture. It only sees a few nodes (`Usda`), so the same sums can be drawn by something else: Blender, for a preview.
The game sets its inputs (Models.hologram): `tint`, its colour; `picture`, the model's own paint, with `painted` at 1; `lamp`, how much this part
shines by itself, its eyes at 1. What makes it one clean figure and not an X-ray is the game drawing its depth first."""
import os

LINES = 0.0021         # metres from one scan line to the next
DRIFT = 0.0022         # how fast they climb (m/s)
SWEEP = 0.45           # metres between two bright bands going up
CLIMB = 0.14           # and how fast those go


def look(g, tint, painted, paint, lamp):
    """What light a point gives off and how much it covers. `paint`: how bright the model's own paint is there, 0 to 1."""
    edge = g.sub(1.0, g.clamp(g.abs(g.dot(g.unit(g.normal()), g.unit(g.view())))))
    rim = g.power(edge, 2.4)
    y, t = g.height(), g.time()
    lines = g.smoothstep(g.sin(g.sub(g.mul(y, 6.28318 / LINES), g.mul(t, 6.28318 * DRIFT / LINES))), -0.55, 0.45)
    # Bright at its upper edge, fading below it.
    band = g.smoothstep(g.fract(g.sub(g.mul(y, 1 / SWEEP), g.mul(t, CLIMB / SWEEP))), 0.86, 1.0)
    above = g.add(g.mul(g.up(), 0.5), 0.5)
    shade = g.add(g.mul(g.sub(1.0, painted), 0.45), g.mul(painted, paint))
    body = g.add(0.05, g.mul(shade, g.add(0.12, g.mul(above, 0.28))))
    light = g.add(g.add(body, g.mul(rim, 0.8)), g.add(g.mul(band, 0.28), g.mul(lamp, 0.85)))
    covers = g.clamp(g.mul(light, g.add(0.5, g.mul(g.max(lines, lamp), 0.5))))
    white = g.clamp(g.add(g.mul(g.mul(rim, rim), 0.75), g.add(g.mul(lamp, 0.7), g.mul(band, 0.18))))
    return g.blend(tint, (1.0, 1.0, 1.0), white), covers


class Usda:
    """Writes the nodes down as USD, the way Reality Composer Pro does. A wire is (path, type); anything else is a number."""

    def __init__(self, at):
        self.at, self.lines, self.count = at, [], 0

    def node(self, kind, out="float", port="out", **inputs):
        name = "N%d" % self.count
        self.count += 1
        text = ['uniform token info:id = "%s"' % kind]
        for key, (sort, value) in inputs.items():
            if isinstance(value, tuple) and value and isinstance(value[0], str):
                text.append("%s inputs:%s.connect = <%s>" % (sort, key, value[0]))
            elif isinstance(value, tuple):
                text.append("%s inputs:%s = (%s)" % (sort, key, ", ".join("%g" % v for v in value)))
            elif isinstance(value, str):
                text.append('%s inputs:%s = "%s"' % (sort, key, value))
            else:
                text.append("%s inputs:%s = %.7g" % (sort, key, value))
        for one in (port if isinstance(port, list) else [port]):
            text.append("%s outputs:%s" % (out, one))
        self.lines.append('        def Shader "%s"\n        {\n%s\n        }\n' % (name, "\n".join("            " + line for line in text)))
        return ["%s/%s.outputs:%s" % (self.at, name, one) for one in port] if isinstance(port, list) else ("%s/%s.outputs:%s" % (self.at, name, port), out)

    def one(self, kind, **inputs): return self.node(kind, **{key: ("float", value) for key, value in inputs.items()})
    def add(self, a, b): return self.one("ND_add_float", in1=a, in2=b)
    def sub(self, a, b): return self.one("ND_subtract_float", in1=a, in2=b)
    def mul(self, a, b): return self.one("ND_multiply_float", in1=a, in2=b)
    def max(self, a, b): return self.one("ND_max_float", in1=a, in2=b)
    def power(self, a, b): return self.one("ND_power_float", in1=a, in2=b)
    def sin(self, a): return self.node("ND_sin_float", **{"in": ("float", a)})
    def abs(self, a): return self.node("ND_absval_float", **{"in": ("float", a)})
    def clamp(self, a): return self.node("ND_clamp_float", **{"in": ("float", a), "low": ("float", 0.0), "high": ("float", 1.0)})
    def fract(self, a): return self.node("ND_realitykit_fractional_float", **{"in": ("float", a)})
    def smoothstep(self, a, low, high): return self.node("ND_smoothstep_float", **{"in": ("float", a), "low": ("float", low), "high": ("float", high)})
    def dot(self, a, b): return self.node("ND_dotproduct_vector3", in1=("vector3f", a), in2=("vector3f", b))
    def unit(self, a): return self.node("ND_normalize_vector3", "vector3f", **{"in": ("vector3f", a)})
    def normal(self): return self.node("ND_normal_vector3", "vector3f", space=("string", "world"))
    def view(self): return self.node("ND_realitykit_viewdirection_vector3", "vector3f", space=("string", "world"))
    def time(self): return self.node("ND_time_float")
    def second(self, a): return (self.node("ND_separate3_vector3", port=["outx", "outy", "outz"], **{"in": ("vector3f", a)})[1], "float")
    def height(self): return self.second(self.node("ND_position_vector3", "vector3f", space=("string", "world")))
    def up(self): return self.second(self.unit(self.normal()))
    def blend(self, a, b, k): return self.node("ND_mix_color3", "color3f", fg=("color3f", b), bg=("color3f", a), mix=("float", k))

    def picture(self, file):
        """How bright the model's paint is, as the eye sees it."""
        paint = self.node("ND_RealityKitTexture2D_color3", "color3f", file=("asset", file), u_wrap_mode=("string", "repeat"), v_wrap_mode=("string", "repeat"))
        # (Out of a colour's three channels: it takes no conversion from a colour to a vector.)
        r, green, b = (( p, "float") for p in self.node("ND_separate3_color3", port=["outr", "outg", "outb"], **{"in": ("color3f", paint)}))
        return self.power(self.add(self.mul(r, 0.2126), self.add(self.mul(green, 0.7152), self.mul(b, 0.0722))), 0.6)

    def surface(self, color, covers):
        return self.node("ND_realitykit_unlit_surfaceshader", "token", color=("color3f", color), opacity=("float", covers),
                         opacityThreshold=("float", 0.0), applyPostProcessToneMap=("bool", 0), hasPremultipliedAlpha=("bool", 0))


def material(name, painted):
    """`painted`: with the model's own paint showing. Without it, it's the same light on a plain shape."""
    at = "/Root/" + name
    g, asks = Usda(at), ["color3f inputs:tint = (0.2, 0.9, 1)", "float inputs:lamp = 0"]
    if painted: asks += ["float inputs:painted = 1", "asset inputs:picture = @./Hologram.jpg@"]
    wire = lambda key, sort: (at + ".inputs:" + key, sort)
    paint = g.picture(wire("picture", "asset")) if painted else 0.0
    color, covers = look(g, wire("tint", "color3f"), wire("painted", "float") if painted else 0.0, paint, wire("lamp", "float"))
    out, _ = g.surface(color, covers)
    return '    def Material "%s"\n    {\n%s\n        token outputs:mtlx:surface.connect = <%s>\n\n%s    }\n' % (
        name, "\n".join("        " + ask for ask in asks), out, "\n".join(g.lines))


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    path = os.path.join(here, "..", "..", "Palmkeep", "Resources", "Hologram.usda")
    text = '#usda 1.0\n(\n    defaultPrim = "Root"\n    metersPerUnit = 1\n    upAxis = "Y"\n)\n\ndef Xform "Root"\n{\n%s\n}\n' % "\n".join(
        [material("Hologram", True), material("Plain", False)])
    open(path, "w").write(text)
    print("%s: %d nodes" % (os.path.normpath(path), text.count("def Shader")))


if __name__ == "__main__":
    main()
