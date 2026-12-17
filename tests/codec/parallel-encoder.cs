using System;
using System.Diagnostics;
using System.IO;
using System.Threading;

class ParallelEncoder {
    public static int Main(string[] args) {
        string trace = Environment.GetEnvironmentVariable("WALKMAN_QA_TRACE");
        var path = Path.Combine(trace, Process.GetCurrentProcess().Id.ToString());
        long bytes = new FileInfo(args[0]).Length;
        File.WriteAllText(path + ".start", DateTime.UtcNow.Ticks.ToString());
        var delayFile = Path.Combine(trace, "delay");
        Thread.Sleep(File.Exists(delayFile) ? int.Parse(File.ReadAllText(delayFile)) :
            bytes < 50000 ? 600 : 1800);
        if (bytes >= 59000 && bytes < 61000) {
            Console.Error.WriteLine("QA requested failure");
            return 5;
        }
        File.Copy(args[0], args[1]);
        File.WriteAllText(path + ".end", DateTime.UtcNow.Ticks.ToString());
        return 0;
    }
}
