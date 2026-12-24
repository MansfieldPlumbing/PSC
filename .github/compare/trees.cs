using System; using System.Diagnostics; using System.Linq.Expressions;
// How long an expression tree takes, stage by stage: made as objects, compiled, called for the first time, and each call after that.
// "once" is the first tree of its size in the process, with everything that the runtime still has to compile for itself.
public static class Trees {
    static Expression<Func<int, int>> Make(int steps) {
        var x = Expression.Parameter(typeof(int), "x"); Expression e = x;
        for (int i = 0; i < steps; i++) e = (i % 4) switch { 0 => Expression.Add(e, Expression.Constant(i)), 1 => Expression.Multiply(e, Expression.Constant(3)), 2 => Expression.ExclusiveOr(e, x), _ => Expression.Subtract(e, x) };
        return Expression.Lambda<Func<int, int>>(e, x);
    }
    static string Take(int steps, int rounds, string name) {
        double made = 0, compiled = 0, first = 0, each = 0; int sum = 0;
        for (int k = 0; k < rounds; k++) {
            long a = Stopwatch.GetTimestamp(); var tree = Make(steps);
            long b = Stopwatch.GetTimestamp(); var call = tree.Compile();
            long c = Stopwatch.GetTimestamp(); sum += call(7);
            long d = Stopwatch.GetTimestamp(); for (int i = 0; i < 1000; i++) sum += call(i);
            long e = Stopwatch.GetTimestamp(); made += b - a; compiled += c - b; first += d - c; each += e - d;
        }
        double unit = 1e6 / Stopwatch.Frequency / rounds;
        return "@@ " + steps + " " + name + " " + (made * unit).ToString("F1") + " " + (compiled * unit).ToString("F1") + " " + (first * unit).ToString("F1") + " " + (each * unit / 1000).ToString("F4") + " " + sum;
    }
    public static string Once(int steps) { return Take(steps, 1, "once"); }
    public static string Many(int steps) { return Take(steps, steps > 500 ? 5 : 50, "many"); }
}
