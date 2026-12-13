<?php

use Io\Poll\Backend;
use Io\Poll\Context;
use Io\Poll\Event;

[$reader, $writer] = stream_socket_pair(STREAM_PF_UNIX, STREAM_SOCK_STREAM, 0);
$poll = new Context(Backend::Epoll);
$watcher = $poll->add(new StreamPollHandle($reader), [Event::Read]);

fwrite($writer, 'ready');
$events = $poll->wait();

if (count($events) !== 1 || ! $watcher->hasTriggered(Event::Read) || fread($reader, 5) !== 'ready') {
    throw new RuntimeException('Epoll did not report the readable stream.');
}

echo 'Epoll reported a readable stream on PHP ', PHP_VERSION, ".\n";
