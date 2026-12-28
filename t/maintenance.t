## no critic

use Modern::Perl;
use Test::More;
use POSIX qw(mktime strftime);
use File::Basename;
use File::Temp qw(tempdir);
use Time::HiRes qw(time sleep);
use File::Slurp qw(write_file);
use Mojo::JSON qw(encode_json);
use IO::Socket::INET;
use FindBin;
use lib ("$FindBin::Bin/../lib", "$FindBin::Bin/lib");
use TestEnv;

use Mojo::IOLoop;
use MagicMountain::Maintenance;
use MagicMountain::Model::Account;
use MagicMountain::Model::Character;
use MagicMountain::Model::Season;

# Maintenance timer/window/backup coverage, merged 2026-12-27 from
# maintenance_backup.t and maintenance_window_deadline.t (plan 3.2) —
# same coverage, one file. The fake-based unit tests run first; the
# backup tests use stub apps with real tempdirs; the window-deadline
# regression (last section) boots a real app with a wedged subprocess.

package FakeLogger;
sub new   { bless { messages => [] }, shift }
sub debug { my $self = shift; push @{$self->{messages}}, [debug => @_] }
sub info  { my $self = shift; push @{$self->{messages}}, [info => @_] }
sub warn  { my $self = shift; push @{$self->{messages}}, [warn  => @_] }


package FakeDailyMaintenance;
sub new { bless { app => $_[1] }, shift }
sub open_bot_window { 0 }
sub app { $_[0]->{app} }

package FakeApp;
sub new {
    my $self = bless {
        log               => FakeLogger->new,
        dataDir           => File::Temp::tempdir(CLEANUP => 1),
        config            => { bots => { count => 0 }, maintenance_bot_deadline_minutes => 10 },
    }, shift;
    $self->{daily_maintenance} = FakeDailyMaintenance->new($self);
    return $self;
}
sub log { shift->{log} }
sub transcript { bless {}, 'FakeTranscript' }
sub dataDir { shift->{dataDir} }
sub config { shift->{config} }
sub daily_maintenance { shift->{daily_maintenance} }
sub characters {
    no warnings 'once';
    state $chars = do {
        package FakeChars;
        sub new { bless {}, shift }
        sub find { [] }
    };
    FakeChars->new;
}



package FakeTranscript;
sub log_event { 1 }

package main;

my $app = FakeApp->new;

my $end_of_day_hour = 12;

my @today = (0, 0, $end_of_day_hour, 15, 5, 2024 - 1900, 0, 0, -1);
my $today_noon  = mktime(@today);
my $before_noon = $today_noon - 3600;
my $after_noon  = $today_noon + 3600;

my @tomorrow = @today;
$tomorrow[3]++;
my $tomorrow_noon = mktime(@tomorrow);

my @day_after = @tomorrow;
$day_after[3]++;
my $day_after_noon = mktime(@day_after);

subtest 'before deadline — does not fire' => sub {
    my $clock = sub { $before_noon };
    my $maint = MagicMountain::Maintenance->new(
        app             => $app,
        end_of_day_hour => $end_of_day_hour,
        clock           => $clock,
    );
    ok !$maint->dailyMaintenance, 'returns false when before deadline';
    ok !$maint->in_maintenance,   'in_maintenance stays false';
};

subtest 'at deadline — fires, in_maintenance was true' => sub {
    my $clock  = sub { $today_noon };
    my $caught = 0;
    my $maint  = MagicMountain::Maintenance->new(
        app             => $app,
        end_of_day_hour => $end_of_day_hour,
        clock           => $clock,
        on_maintenance  => sub {
            $caught = $_[0]->in_maintenance;
        },
    );
    my $result = $maint->dailyMaintenance;
    ok $result,                    'returns true at deadline';
    ok $caught,                    'in_maintenance was true during callback';
    ok !$maint->in_maintenance,    'in_maintenance cleared after';
    cmp_ok $maint->next_run, '>=', $tomorrow_noon,
        'next_run advanced to next day';
};

subtest 'same day, already ran — does not fire again' => sub {
    my $clock = sub { $after_noon };
    my $maint = MagicMountain::Maintenance->new(
        app             => $app,
        end_of_day_hour => $end_of_day_hour,
        clock           => $clock,
    );
    $maint->next_run($tomorrow_noon);
    ok !$maint->dailyMaintenance, 'returns false after already ran today';
};

subtest 'next day at deadline — fires again' => sub {
    my $clock = sub { $tomorrow_noon };
    my $maint = MagicMountain::Maintenance->new(
        app             => $app,
        end_of_day_hour => $end_of_day_hour,
        clock           => $clock,
    );
    my $result = $maint->dailyMaintenance;
    ok $result, 'returns true at next day deadline';
    ok !$maint->in_maintenance, 'in_maintenance cleared after';
    cmp_ok $maint->next_run, '>=', $day_after_noon,
        'next_run advanced to day after tomorrow';
};

subtest 'mark_bot_window_open records opened_at and rollover resets it' => sub {
    my $maint = MagicMountain::Maintenance->new(
        app             => $app,
        end_of_day_hour => $end_of_day_hour,
        clock           => sub { $today_noon },
    );
    $maint->mark_bot_window_open;
    ok $maint->bot_window_open, 'window open after mark';
    is $maint->bot_window_opened_at, $today_noon, 'opened_at recorded from clock';
    $maint->force_close_window('test rollover');
    ok !$maint->bot_window_open,           'window closed by rollover';
    is $maint->bot_window_opened_at, 0,    'opened_at reset by rollover';
};

subtest 'window open within deadline — stays open' => sub {
    my $now   = $today_noon + 60;
    my $maint = MagicMountain::Maintenance->new(
        app             => $app,
        end_of_day_hour => $end_of_day_hour,
        clock           => sub { $now },
    );
    $maint->next_run($before_noon);
    $maint->mark_bot_window_open;
    ok !$maint->dailyMaintenance, 'returns false while window open';
    ok $maint->bot_window_open,   'window stays open before deadline';
    is $maint->bot_window_opened_at, $now, 'opened_at unchanged';
};

subtest 'window open past deadline — watchdog force-closes' => sub {
    my $now   = $today_noon;
    my $clock = sub { $now };
    my $caught = 0;
    my $maint  = MagicMountain::Maintenance->new(
        app             => $app,
        end_of_day_hour => $end_of_day_hour,
        clock           => $clock,
        on_maintenance  => sub { $caught = $_[0]->in_maintenance },
    );
    $maint->next_run($tomorrow_noon);
    $maint->mark_bot_window_open;
    $now = $today_noon + 600;
    ok $maint->dailyMaintenance,  'watchdog returns true past deadline';
    ok !$maint->bot_window_open,  'window force-closed by watchdog';
    is $maint->bot_window_opened_at, 0, 'opened_at reset';
    ok $caught, 'maintenance ran (in_maintenance true during callback)';
};

subtest 'watchdog force-close reaps the bot process before rolling over (P1.3)' => sub {
    my $now   = $today_noon;
    my $maint = MagicMountain::Maintenance->new(
        app             => $app,
        end_of_day_hour => $end_of_day_hour,
        clock           => sub { $now },
    );
    $maint->next_run($tomorrow_noon);
    $maint->mark_bot_window_open;

    # Stand-in bot process: lives until it is signalled. The pre-fix
    # watchdog rolled over without touching it, leaving a bot alive to act
    # on the daemon after the day changed.
    my $pid = fork;
    defined $pid or die "fork failed: $!";
    if ($pid == 0) {
        $SIG{TERM} = sub { POSIX::_exit(0) };
        sleep 30;
        POSIX::_exit(0);
    }
    $maint->bot_turn_pid($pid);

    $now = $today_noon + 601;    # past the 600s deadline

    # Drive the real event loop: the grace-period reap poll is a Mojo
    # recurring timer, so the window must stay open across ticks until the
    # bot process is confirmed dead (or the bounded grace expires).
    my $start = time;
    my $ticks = 0;
    while ($maint->bot_window_open && time - $start < 15) {
        $maint->dailyMaintenance;
        Mojo::IOLoop->one_tick;
        sleep 0.05;
        $ticks++;
    }

    ok !$maint->bot_window_open, 'window force-closed past the deadline';
    cmp_ok $ticks, '>', 5,
        'window stayed open across ticks while the reap poll ran';

    # The bot must be gone: reap it and confirm it died from the TERM.
    my $reaped;
    for (1 .. 40) {
        $reaped = waitpid($pid, POSIX::WNOHANG);
        last if $reaped == $pid || $reaped == -1;
        sleep 0.05;
    }
    is $reaped, $pid, 'bot process was killed by the force-close';
};

subtest 'after watchdog close — next tick does not re-open' => sub {
    my $now   = $today_noon;
    my $clock = sub { $now };
    my $maint = MagicMountain::Maintenance->new(
        app             => $app,
        end_of_day_hour => $end_of_day_hour,
        clock           => $clock,
    );
    $maint->next_run($tomorrow_noon);
    $maint->mark_bot_window_open;
    $now += 600;
    ok $maint->dailyMaintenance, 'watchdog force-closes overdue window';
    ok !$maint->bot_window_open, 'window closed';
    ok !$maint->dailyMaintenance,    'subsequent tick gated by next_run';
    ok !$maint->bot_window_open, 'still closed, no re-open';
};

# ── From maintenance_backup.t ─────────────────────────────────────────

# Exercises the production MagicMountain::Maintenance::backup_data.
# (This file previously re-implemented the backup logic inline and tested
# its own copy — see docs/review/ACTION_ITEMS.md P0.3.)

# Minimal stub app: backup_data only reads app->dataDir.
{
    package StubApp;
    sub new {
        my ($class, %args) = @_;
        return bless { dataDir => $args{dataDir} }, $class;
    }
    sub dataDir { $_[0]{dataDir} }
}

sub maintenance_for {
    my ($data_dir) = @_;
    return MagicMountain::Maintenance->new(app => StubApp->new(dataDir => $data_dir));
}

subtest 'backup creates timestamped copies of JSON files' => sub {
    my $data_dir = tempdir(CLEANUP => 1);

    write_file("$data_dir/accounts.json", encode_json({ a1 => { id => 'a1' } }));
    write_file("$data_dir/characters.json", encode_json({ c1 => { id => 'c1' } }));

    maintenance_for($data_dir)->backup_data;

    my @backup_files = glob "$data_dir/backups/*/*.json";
    is(scalar @backup_files, 2, 'two backup files created');

    my @basenames = map { (fileparse($_, '.json'))[0] } @backup_files;
    for my $expected (qw(accounts characters)) {
        ok(grep { /^\Q$expected\E\.\d{8}_\d{6}$/ } @basenames,
            "backup file for $expected exists");
    }

    ok(-f "$data_dir/accounts.json", 'original accounts.json still exists');
    ok(-f "$data_dir/characters.json", 'original characters.json still exists');
};

subtest 'backup failure warns but does not block' => sub {
    my $data_dir = tempdir(CLEANUP => 1);

    write_file("$data_dir/game.json", encode_json({ g1 => { id => 'g1' } }));

    my $warn_count = 0;
    local $SIG{__WARN__} = sub { $warn_count++ };

    # First call creates the backups tree; it must succeed without warnings.
    maintenance_for($data_dir)->backup_data;
    is($warn_count, 0, 'no warnings on normal backup');

    # Make the day dir read-only so the production copy fails, then back up
    # again and assert the failure path: warn, do not die.
    my $day_dir = "$data_dir/backups/" . strftime('%Y-%m-%d', gmtime);
    chmod 0555, $day_dir;

    write_file("$data_dir/more.json", encode_json({ m1 => { id => 'm1' } }));

    my $warn_before = $warn_count;
    eval { maintenance_for($data_dir)->backup_data };
    is($@, '', 'backup failure does not die');
    ok($warn_count > $warn_before, 'backup failure warns');

    chmod 0755, $day_dir;
};

# ── From maintenance_window_deadline.t ────────────────────────────────
# P1.3-class regression: a bot-turn subprocess wedged on an unresponsive
# daemon must not hold the bot window open past the deadline. Own world:
# real app, short deadline, hung TCP listener standing in for the daemon.
{
    my $acceptor;

    END {
        kill('TERM', $acceptor) if defined $acceptor;
        waitpid($acceptor, 0)   if defined $acceptor;
    }

    my $data_dir = tempdir(CLEANUP => 1);
    $ENV{MM_DATA_DIR} = $data_dir;

    my $svc_token = 'test-bot-token-abc123';
    write_file("$data_dir/magic_mountain.yml", <<"YAML");
bots:
  count: 1
  profiles:
    - id: greed_desperate
bot_service_token: $svc_token
maintenance_bot_deadline_minutes: 0.05
YAML
    $ENV{MM_CFG_FILE}       = "$data_dir/magic_mountain.yml";
    $ENV{MM_SKIP_SEASON_CHECK} = 1;

    MagicMountain::Model::Season->new(file => "$data_dir/seasons.json")
        ->create(
            id            => 's1',
            label         => 'Test Season',
            status        => 'active',
            day           => 3,
            length        => 30,
            faction_state => {},
        )->save;

    my $accts = MagicMountain::Model::Account->new(file => "$data_dir/accounts.json");
    my $bot_a = $accts->create(username => 'bot-greed_desperate-001');
    $bot_a->save;

    my $human_a = $accts->create(username => 'player');
    $human_a->save;

    my $chars = MagicMountain::Model::Character->new(file => "$data_dir/characters.json");
    $chars->create(
        name              => 'bot-greed_desperate-001',
        account_id        => $bot_a->getCol('id'),
        season_id         => 's1',
        score             => 0,
        scrap             => 0,
        action_points     => 15,
        action_points_max => 15,
        is_bot            => 1,
        bot_profile_id    => 'greed_desperate',
        faction_sales     => {},
        standing          => {},
        faction_snubs     => {},
    )->save;
    $chars->create(
        name              => 'player',
        account_id        => $human_a->getCol('id'),
        season_id         => 's1',
        score             => 42,
        scrap             => 10,
        action_points     => 5,
        action_points_max => 15,
        is_bot            => 0,
    )->save;

    MagicMountain::Model::Account->new(file => "$data_dir/sessions.json")->save;

    my $t   = TestEnv->create_app;
    my $app = $t->app;
    $app->config->{bot_service_token}                = $svc_token;
    $app->config->{maintenance_bot_deadline_minutes} = 0.05;

    # A TCP listener that accepts connections but never responds. The bot-turn
    # subprocess connects to it and blocks forever, so its completion callback
    # can never fire — the exact "lost subprocess signal" incident of 2026-09-08.
    my $hang = IO::Socket::INET->new(
        Listen    => 5,
        LocalAddr => '127.0.0.1:0',
        ReuseAddr => 1,
        Proto     => 'tcp',
    ) or die "hang server: $!";
    my $hang_port = $hang->sockport;

    $acceptor = fork;
    die "fork failed" unless defined $acceptor;
    if ($acceptor == 0) {
        local $SIG{TERM} = sub { POSIX::_exit(0) };
        my @held;
        while (1) {
            my $c = $hang->accept or next;
            push @held, $c;
        }
    }
    $ENV{MOUNTAIN_DAEMON_URL} = "http://127.0.0.1:$hang_port";

    my $maint     = $app->maintenance;
    my $day_before = $app->seasons->get('s1')->getCol('day');

    subtest 'bot window force-closes at deadline despite a wedged subprocess' => sub {
        my $start  = time;
        my $opened = $app->daily_maintenance->open_bot_window($maint);
        ok $opened, 'bot window opened through production entry point';
        ok $maint->bot_window_open, 'window is open immediately';

        # Drive the real Mojo event loop so the subprocess spawns and the deadline
        # timer runs. The subprocess never completes (hung on the listener), so
        # under the pre-fix code the window stays open forever and this hits the cap.
        my $end = $start + 20;
        while ($maint->bot_window_open && time < $end) {
            Mojo::IOLoop->one_tick;
            sleep 0.05;
        }
        my $elapsed = time - $start;

        ok !$maint->bot_window_open,
            'window force-closed by the deadline even with a wedged bot subprocess'
            or diag sprintf(
            'window still open after %.1fs cap — the pre-fix failure mode', $elapsed);

        ok $elapsed >= 2.5,
            sprintf('closed via the deadline timer (%.1fs), not a completion callback', $elapsed);

        $app->seasons->load;
        is $app->seasons->get('s1')->getCol('day'), $day_before + 1,
            'rollover ran — day advanced';
        ok !$maint->in_maintenance, 'in_maintenance cleared after force-close';
        my $opened_at = $maint->can('bot_window_opened_at') ? $maint->bot_window_opened_at : undef;
        is $opened_at, 0, 'opened_at reset after force-close';
    };
}

done_testing;
