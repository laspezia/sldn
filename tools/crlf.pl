# Приводит исходники к виду проекта: UTF-8 с BOM и CRLF. perl tools/crlf.pl <файлы>
use strict; use warnings;
for my $f (@ARGV) {
	open(my $h, '<:raw', $f) or die "$f: $!"; local $/; my $t = <$h>; close $h;
	my $was = $t;
	$t =~ s/^\xEF\xBB\xBF//; $t =~ s/\r\n/\n/g; $t =~ s/\n/\r\n/g;
	$t = "\xEF\xBB\xBF" . $t;
	next if $t eq $was;
	open($h, '>:raw', $f) or die "$f: $!"; print $h $t; close $h; print "$f\n";
}
