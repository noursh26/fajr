<?php

namespace Tests;

use Carbon\CarbonImmutable;
use Illuminate\Foundation\Testing\TestCase as BaseTestCase;

abstract class TestCase extends BaseTestCase
{
    protected function setUp(): void
    {
        parent::setUp();
        // Tests build "today's Fajr" from the clock, and the server refuses captures from the
        // future. Pin the clock to midday in Amman (after Fajr) so a run at night behaves the
        // same as one in the afternoon. FAJR_TEST_NOW overrides it.
        $at = getenv('FAJR_TEST_NOW');
        $this->travelTo($at
            ? CarbonImmutable::parse($at)
            : CarbonImmutable::now('Asia/Amman')->setTime(12, 0)->utc());
    }
}
