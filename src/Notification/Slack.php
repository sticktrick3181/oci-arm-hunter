<?php


namespace Hitrov\Notification;


use Hitrov\Exception\CurlException;
use Hitrov\Interfaces\NotifierInterface;
use JsonException;

class Slack implements NotifierInterface
{
    /**
     * @param string $message
     * @return array
     * @throws CurlException|JsonException
     */
    public function notify(string $message): array
    {
        $webhookUrl = getenv('SLACK_WEBHOOK_URL');

        $payload = json_encode([
            'text' => "OCI instance created! :rocket:\n```$message```",
        ], JSON_THROW_ON_ERROR);

        $curl = curl_init();
        curl_setopt_array($curl, [
            CURLOPT_URL => $webhookUrl,
            CURLOPT_RETURNTRANSFER => true,
            CURLOPT_TIMEOUT => 10,
            CURLOPT_CUSTOMREQUEST => 'POST',
            CURLOPT_POSTFIELDS => $payload,
            CURLOPT_HTTPHEADER => ['Content-Type: application/json'],
        ]);

        $response = curl_exec($curl);
        $error = curl_error($curl);
        $errNo = curl_errno($curl);
        $httpCode = (int) curl_getinfo($curl, CURLINFO_HTTP_CODE);

        if ($response === false || ($error && $errNo)) {
            throw new CurlException("curl error occurred: $error, response: $response", $errNo);
        }

        return ['http_code' => $httpCode, 'response' => $response];
    }

    public function isSupported(): bool
    {
        return !empty(getenv('SLACK_WEBHOOK_URL'));
    }
}
