using System;
using System.Collections.Generic;
using System.Threading.Tasks;
using JoobQ;

var welcomeEmail = JobDefinition.Define("welcome.email", "default", 3, (payload, ctx) =>
{
    var to = payload?["to"]?.GetValue<string>();
    Console.WriteLine($"Welcome email sent to {to}");
    return Task.FromResult<object?>(new Dictionary<string, object?> { ["sent_to"] = to });
});

var client = new JoobQClient(
    Environment.GetEnvironmentVariable("JOOBQ_GATEWAY_URL")!,
    Environment.GetEnvironmentVariable("JOOBQ_SDK_TOKEN")!);
var worker = new JoobQWorker(client, "welcome-worker-1", new[] { "default" });
worker.Register(welcomeEmail);
await worker.RunAsync();
