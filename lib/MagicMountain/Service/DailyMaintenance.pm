package MagicMountain::Service::DailyMaintenance;
use Mojo::Base '-base', '-signatures';

use Mojo::UserAgent;
use Mojo::IOLoop;
use POSIX ();

use MagicMountain::Bot::Agent;
use MagicMountain::Bot::Routine;
use MagicMountain::Service::SeasonFinalizer;

has app => sub { die "app is required" };

sub run_day ($self, $maint) {
    my $season = $self->app->active_season;
    return unless $season;

    $season->setCol('daily_modifiers', {});
    $season->setCol('global_event_text', undef);

    my $day    = $season->getCol('day') + 1;
    $self->app->log->info(sprintf("Maintenance: %s day %d -> %d",
        $season->getCol('label') // '?', $day - 1, $day));
    $season->setCol('day', $day);
    $season->save;

    $self->app->characters->load;
    my $chars = $self->app->characters->find(sub { $_[0]->{season_id} eq $season->getCol('id') });
    for my $char (@$chars) {
        my $max = $char->getCol('action_points_max') // $self->app->config->{default_action_points};
        $char->setCol('action_points', $max);
        $char->setCol('smuggle_reroll_used', 0);
        $char->save;
    }

    # Compute each shed item's decayed value
    my $shed = $self->app->shed;
    $shed->load;

    for my $id (keys %{ $shed->table }) {
        my $item = $shed->get($id) or next;
        my ($decayed_value, $multipler) = $item->apply_daily_decay();
        # ensure updated row data
        $item = $shed->get($id);
        $self->app->log_event({
            type         => 'decay_tick',
            shed_item_id => $item->getCol('id'),
            char_id      => $item->getCol('char_id'),
            artifact_id  => $item->getCol('artifact_id'),
            days_in_shed => $item->getCol('days_in_shed'),
            condition    => $item->getCol('condition'),
            decayed_value => $decayed_value,
            multiplier    => sprintf('%.4f', $multipler),
            narrative     => sprintf("%s day %d: %s (value %d, mult %s).",
                $item->getCol('artifact_id') // 'unknown',
                $item->getCol('days_in_shed'), 
                $item->getCol('condition'), 
                $decayed_value, 
                sprintf('%.2f', $multipler))
        }, 'shed');
    }

    my $fs = $season->getCol('faction_state') // {};
    for my $fid (keys %$fs) {
        $fs->{$fid}->{daily_intake} = 0;
        $fs->{$fid}->{days_since_purchase}++;
    }
    $season->setCol('faction_state', $fs);

    $self->app->dominance_service->calculate_climate($season);

    if ($self->app->can('random_events')) {
        my $global_event = $self->app->random_events->draw(
            pool    => 'global',
            trigger => 'day_start',
            context => {
                season        => $season,
                faction_state => $fs,
            },
        );
        if ($global_event) {
            # draw() applied the event's effects inline against the same
            # $ctx (live $season) — no second apply pass here; it used to
            # re-enter apply_effects on the returned summary hash, which
            # carries no 'effects' key and was a silent no-op (P2.4).
            $season->setCol('global_event_text', $global_event->{text});
            $self->app->log->info(
                sprintf("Global event [%s]: %s", $global_event->{id}, $global_event->{text})
            );
        }
    }

    my $crier_opts = $maint->_catching_up ? { time_warp => 1 } : {};
    my $msg = $self->app->crier->generate($season, $crier_opts);
    $season->setCol('crier_message', $msg);
    $season->setCol('crier_snapshot', $season->getCol('faction_state'));

    for my $fid (keys %$fs) {
        $self->app->faction_snapshots->create(
            season_id          => $season->getCol('id'),
            day                => $day,
            faction_id         => $fid,
            influence          => $fs->{$fid}{influence} // 0,
            artifacts_received => $fs->{$fid}{artifacts_received} // 0,
            intake_by_trait    => $fs->{$fid}{intake_by_trait} // {},
        )->save;
    }

    $season->setCol('faction_state', $fs);

    $self->app->log_event({
        type      => 'faction_snapshot',
        day       => $day,
        factions  => $season->getCol('faction_state') // {},
        narrative => sprintf("Day %d faction snapshot: %s",
            $day, $msg // 'no message'),
    }, 'season');

    $season->setCol('last_maintenance', CORE::time);
    $season->save;

    my $length = $season->getCol('length');
    if ($day > $length) {
        $self->app->log->info(sprintf(
            "Season '%s' day %d exceeds configured length %d — finalizing",
            $season->getCol('label'), $day, $length
        ));
        MagicMountain::Service::SeasonFinalizer->new(app => $self->app)->finalize;
    }
}

sub catch_up_missed_cycles ($self) {
    my $app = $self->app;
    $app->seasons->load;
    my $active = $app->seasons->find(sub { ($_[0]->{status} // '') eq 'active' });
    return unless @$active;

    my $season = $active->[0];
    my $day    = $season->getCol('day') // 0;
    my $length = $season->getCol('length') // 30;
    if ($day > $length) {
        $app->log->info(sprintf(
            "Auto-finalizing season '%s' at day %d (length %d)",
            $season->getCol('label') // '?', $day, $length
        ));
        MagicMountain::Service::SeasonFinalizer->new(app => $app)->finalize;
        return;
    }

    my $last = $season->getCol('last_maintenance');
    return unless defined $last;

    my $maint = $app->maintenance;
    my $boundary = $maint->recent_maintenance_boundary;

    if ($last < $boundary) {
        my $missed = int(($boundary - $last) / 86400);
        $app->log->info("Catch-up: $missed missed maintenance cycle(s)");
        $maint->catch_up($missed);
    }
}

sub open_bot_window ($self, $maint) {
    my $app = $self->app;

    my $bots_cfg = $app->config->{bots} // {};
    return 0 unless ($bots_cfg->{count} // 0) > 0;

    $app->characters->load;
    my $bot_chars = $app->characters->find(sub {
        $_[0]->{season_id} eq $app->active_season->getCol('id')
        && $_[0]->{is_bot}
    });
    return 0 unless @$bot_chars;

    $maint->mark_bot_window_open;

    my $daemon_url = $ENV{MOUNTAIN_DAEMON_URL} // $app->config->{port} // 9000;
    $daemon_url = "http://localhost:$daemon_url" if $daemon_url =~ /^\d+$/;
    $daemon_url =~ s|/$||;

    my $deadline_seconds = $maint->bot_window_deadline_seconds;
    $app->log->info(sprintf("Opening bot window (deadline: %.0fs)", $deadline_seconds));

    my $deadline_timer;
    my $deadline_fired = 0;
    my $subprocess;

    $subprocess = Mojo::IOLoop->subprocess(
        sub ($subprocess) {
            my $grandchild = fork;
            die "fork failed: $!" unless defined $grandchild;
            if ($grandchild == 0) {
                local $ENV{MM_SKIP_CATCHUP} = '1';
                local $ENV{MOUNTAIN_DAEMON_URL} = $daemon_url;
                exec $^X, '-Ilib', 'script/mountain', 'bot-turn' or POSIX::_exit(127);
            }
            $subprocess->progress($grandchild);
            $SIG{TERM} = sub {
                kill('TERM', $grandchild) if $grandchild && kill(0, $grandchild);
                exit(1);
            };
            waitpid $grandchild, 0;
            return $? >> 8;
        },
        sub ($subprocess, $err, @results) {
            my $exit_code = $results[0] // -1;
            # NOTE: Mojo::IOLoop->cancel does not exist (class method); the
            # timer-removal API is ->remove. Pre-P1.3 this line threw in the
            # completion callback, so a normal bot-window finish never rolled
            # over and the window had to wait for the watchdog.
            Mojo::IOLoop->remove($deadline_timer) if $deadline_timer;
            # Normal completion: the bot process is already reaped by the
            # worker, so nothing to fence. (If a force-close grace period is
            # in flight, _rollover is a no-op — the grace poll owns it.)
            $maint->bot_turn_pid(0);
            $maint->bot_worker_pid(0);
            $app->log->info("Bot window finished with code $exit_code");
            $maint->_rollover;
        },
    );

    # P1.3: publish both pids on the maintenance object so the deadline
    # timer and the watchdog can TERM *and reap* before rolling over.
    $subprocess->on(progress => sub ($subprocess, $pid) {
        $maint->bot_turn_pid($pid);
        $app->log->debug("Bot-turn subprocess pid: $pid");
    });

    # The worker pid is not available until Mojo::IOLoop::Subprocess forks
    # it on the next tick, so capture it there.
    Mojo::IOLoop->next_tick(sub {
        $maint->bot_worker_pid($subprocess->pid) if $subprocess->pid;
    });

    if ($deadline_seconds > 0) {
        $deadline_timer = Mojo::IOLoop->timer($deadline_seconds => sub {
            return if $deadline_fired++;
            $maint->force_close_window(
                "Bot window deadline reached — closing window regardless");
        });
    }

    return 1;
}

1;
