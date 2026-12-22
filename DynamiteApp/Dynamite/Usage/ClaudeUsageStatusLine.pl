use strict;
use warnings;
use File::Path qw(make_path);
use File::Temp qw(tempfile);
use JSON::PP;
use Time::HiRes qw(time);

# Persist only quota fields emitted by Claude Code's documented Status Line.
local $/;
my $input = eval { decode_json(scalar <STDIN>) };
exit 0 unless ref($input) eq 'HASH';
my $limits = ref($input->{rate_limits}) eq 'HASH' ? $input->{rate_limits} : {};
my %snapshot = (updatedAt => int(time() * 1000));
my @labels;
for my $entry (['five_hour', '5h'], ['seven_day', '7d']) {
    my ($key, $label) = @$entry;
    my $window = $limits->{$key};
    next unless ref($window) eq 'HASH';
    my $used = $window->{used_percentage};
    next if !defined($used) || ref($used) || $used !~ /\A\d+(?:\.\d+)?\z/ || $used > 100;
    $snapshot{$key} = {used_percentage => 0 + $used};
    my $reset = $window->{resets_at};
    $snapshot{$key}{resets_at} = 0 + $reset if defined($reset) && !ref($reset) && $reset =~ /\A\d{1,12}\z/;
    push @labels, sprintf('%s %.0f%% used', $label, $used);
}

my $home = (getpwuid($<))[7] or exit 0;
my $directory = "$home/Library/Application Support/Dynamite";
umask 0077;
make_path($directory);
my ($file, $temporary) = tempfile('claude-usage-XXXXXX', DIR => $directory, UNLINK => 1);
print {$file} encode_json(\%snapshot);
close $file or exit 1;
rename $temporary, "$directory/ClaudeUsage.json" or exit 1;
print join(' | ', @labels), "\n" if @labels;
