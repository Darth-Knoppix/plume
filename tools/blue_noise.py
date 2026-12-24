"""Generate the seamless 64x64 R8 threshold map used by all renderers."""
from math import exp
from pathlib import Path
from random import Random

SIDE = 64
N = SIDE * SIDE
# Void-and-cluster ranking on a torus. Truncate the Gaussian at five sigma.
kernel = [(x, y, exp(-(x*x+y*y)/(2*1.5**2)))
          for y in range(-8, 9) for x in range(-8, 9)]
density = [0.] * N
occupied = [False] * N


def set_dot(i, active):
    occupied[i] = active
    x, y = i % SIDE, i // SIDE
    sign = 1 if active else -1
    for dx, dy, weight in kernel:
        j = (y+dy) % SIDE * SIDE + (x+dx) % SIDE
        density[j] += sign * weight


def extreme(active):
    choose = max if active else min
    return choose((i for i in range(N) if occupied[i] == active), key=density.__getitem__)


def generate():
    count = N // 10
    for i in Random(247).sample(range(N), count):
        set_dot(i, True)
    while True:
        cluster = extreme(True)
        set_dot(cluster, False)
        void = extreme(False)
        set_dot(void, True)
        if cluster == void:
            break
    seed = occupied.copy()
    ranks = [0] * N
    for rank in reversed(range(count)):
        i = extreme(True)
        ranks[i] = rank
        set_dot(i, False)
    for i, dot in enumerate(seed):
        if dot:
            set_dot(i, True)
    # Above half coverage, the largest void is the tightest cluster of holes.
    for rank in range(count, N):
        i = extreme(False)
        ranks[i] = rank
        set_dot(i, True)
    data = bytes(rank * 256 // N for rank in ranks)
    assert all(data.count(v) == N // 256 for v in range(256))
    Path(__file__).resolve().parents[1].joinpath('blue-noise.r8').write_bytes(data)


if __name__ == '__main__':
    generate()
