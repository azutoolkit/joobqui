<?php
declare(strict_types=1);

require_once 'JoobQClient.php';

use JoobQ\ExecutionContext;
use JoobQ\Job;
use JoobQ\JoobQClient;
use JoobQ\JoobQWorker;

final class WelcomeEmail extends Job
{
    public static function jobName(): string
    {
        return 'welcome.email';
    }

    public static function perform(array $payload, ExecutionContext $ctx): mixed
    {
        echo "Welcome email sent to {$payload['to']}\n";
        return ['sent_to' => $payload['to']];
    }
}

$client = new JoobQClient((string)getenv('JOOBQ_GATEWAY_URL'), (string)getenv('JOOBQ_SDK_TOKEN'));
$worker = new JoobQWorker($client, 'welcome-worker-1', ['default']);
$worker->registerJob(WelcomeEmail::class);
$worker->run();
