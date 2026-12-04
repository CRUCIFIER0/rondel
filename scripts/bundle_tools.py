#!/usr/bin/env python3
"""Makes self-contained copies of Homebrew's ffmpeg, ffprobe, pandoc and cwebp for Rondel.app.

Copies each tool plus every non-system dylib it (transitively) links, rewrites the load
commands to @loader_path-relative paths, and code-signs everything. Output layout:

    <out>/bin/ffmpeg …        → Contents/Resources/bin
    <out>/lib/libx264.dylib … → Contents/Resources/lib

Usage: bundle_tools.py <out-dir> <codesign-identity or ->
"""
import os, re, shutil, subprocess, sys

TOOLS = ["ffmpeg", "ffprobe", "pandoc", "cwebp"]
BREW = ["/opt/homebrew", "/usr/local"]
SYSTEM = ("/usr/lib/", "/System/")


def run(*cmd, quiet=False):
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode != 0 and not quiet:
        sys.exit(f"failed: {' '.join(cmd)}\n{r.stderr}")
    return r.stdout


def deps(path):
    """Load commands of a Mach-O file (excluding its own install name)."""
    lines = run("otool", "-L", path).splitlines()[1:]
    out = [l.strip().split(" (")[0] for l in lines]
    ident = run("otool", "-D", path).splitlines()[1:]
    return [d for d in out if not (ident and d == ident[0].strip())]


def rpaths(path):
    text = run("otool", "-l", path)
    return re.findall(r"cmd LC_RPATH\n\s+cmdsize \d+\n\s+path (.+?) \(offset", text)


def resolve(dep, loader_real):
    """Absolute path of a dependency, or None for system libraries."""
    if dep.startswith(SYSTEM):
        return None
    base = os.path.dirname(loader_real)
    if dep.startswith("@loader_path/") or dep.startswith("@executable_path/"):
        cand = os.path.join(base, dep.split("/", 1)[1])
        return os.path.realpath(cand) if os.path.exists(cand) else None
    if dep.startswith("@rpath/"):
        for rp in rpaths(loader_real):
            rp = rp.replace("@loader_path", base).replace("@executable_path", base)
            cand = os.path.join(rp, dep[len("@rpath/"):])
            if os.path.exists(cand):
                return os.path.realpath(cand)
        return None
    if any(dep.startswith(b) for b in BREW) and os.path.exists(dep):
        return os.path.realpath(dep)
    return None


def main():
    out, identity = sys.argv[1], sys.argv[2]
    bin_dir, lib_dir = os.path.join(out, "bin"), os.path.join(out, "lib")
    shutil.rmtree(out, ignore_errors=True)
    os.makedirs(bin_dir); os.makedirs(lib_dir)

    queue = []  # (bundled path, original real path, is_lib)
    for t in TOOLS:
        src = shutil.which(t, path="/opt/homebrew/bin:/usr/local/bin")
        if not src:
            print(f"skip {t}: not installed"); continue
        real = os.path.realpath(src)
        dst = os.path.join(bin_dir, t)
        shutil.copy2(real, dst); os.chmod(dst, 0o755)
        queue.append((dst, real, False))

    copied = {}
    i = 0
    while i < len(queue):
        path, real, is_lib = queue[i]; i += 1
        for dep in deps(path):
            target = resolve(dep, real)
            if not target:
                continue
            name = os.path.basename(target)
            if name not in copied:
                dst = os.path.join(lib_dir, name)
                shutil.copy2(target, dst); os.chmod(dst, 0o755)
                copied[name] = dst
                run("install_name_tool", "-id", f"@loader_path/{name}", dst, quiet=True)
                queue.append((dst, target, True))
            new = f"@loader_path/{name}" if is_lib else f"@loader_path/../lib/{name}"
            run("install_name_tool", "-change", dep, new, path, quiet=True)
        for rp in rpaths(path):  # drop rpaths into Homebrew
            if any(rp.startswith(b) for b in BREW):
                run("install_name_tool", "-delete_rpath", rp, path, quiet=True)

    # Shrink pandoc's symbol table (it's ~280 MB with symbols).
    pandoc = os.path.join(bin_dir, "pandoc")
    if os.path.exists(pandoc):
        run("strip", "-S", "-x", pandoc, quiet=True)

    # Verify nothing still points at Homebrew.
    leftovers = []
    for d in (bin_dir, lib_dir):
        for f in os.listdir(d):
            p = os.path.join(d, f)
            leftovers += [f"{f} → {x}" for x in deps(p) if any(x.startswith(b) for b in BREW)]
    if leftovers:
        sys.exit("still linked to Homebrew:\n" + "\n".join(leftovers))

    for d in (lib_dir, bin_dir):
        for f in sorted(os.listdir(d)):
            run("codesign", "--force", "--sign", identity, "--timestamp=none", os.path.join(d, f))
    print(f"bundled {len([q for q in queue if not q[2]])} tools + {len(copied)} libraries")


if __name__ == "__main__":
    main()
