/// The Factory sounds and drum kits as Korg's own manuals list them: numbers and names, nothing else.
///
/// Read by program from the tables of these manuals. The Pa5X list was read in two ways that agree on all 2,413 lines, and samples of every list
/// were compared with the printed page.
///
/// | Mark | Manual | Pages | Entries |
/// |---|---|---|---|
/// | 5 | Pa5X User Manual v1.5 | 1592 to 1643 | 2,413 |
/// | 4 | Pa4X User Manual, OS 3.1 | 1020 to 1057 | 2,059 |
/// | 1 | Pa1000 User Manual | 978 to 1010 | 1,894 |
/// | 7 | Pa700 User Manual | 953 to 984 | 1,845 |
/// | 3 | Pa3X Advanced Edit, OS 1.0, and the new sounds of OS 1.5 | 188 to 213, iii to iv | 1,280 |
/// | 9 | Pa900 User Manual, OS 1.3 | 318 to 333 | 1,279 |
/// | 6 | Pa600 User Manual, OS 2.1 | 295 to 306 | 1,113 |
/// | 0 | Pa300 User Manual | 284 to 295 | 1,114 |
///
/// `@121.24` begins a bank, by CC 0 and CC 32. Each line below it is a program number and its names, each name after the marks of the models that use it.
enum KorgSoundList {
    static let text = """
    @0.0
    0|5417 AcousticPiano XG
    1|5417 Bright Piano XG
    2|5417 E.Grand Piano XG
    3|5417 Honky-Tonk XG
    4|5417 E. Piano 1 XG
    5|5417 E. Piano 2 XG
    6|5417 Harpsichord XG
    7|5417 Clav XG
    8|5417 Celesta XG
    9|5417 Glockenspiel XG
    10|5417 Music Box XG
    11|5417 Vibraphone XG
    12|5417 Marimba XG
    13|5417 Xylophone XG
    14|5417 Tubular Bell XG
    15|5417 Dulcimer XG
    16|5417 Drawbar Org XG
    17|5417 Perc.Organ XG
    18|5417 Rock Organ XG
    19|5417 Church Organ XG
    20|5417 Reed Organ XG
    21|5417 Accordion XG
    22|5417 Harmonica XG
    23|5417 Tango Accord.XG
    24|5417 Nylon Guitar XG
    25|5417 Steel Guitar XG
    26|5417 Jazz Guitar XG
    27|5417 Clean Guitar XG
    28|5417 Muted Guitar XG
    29|5417 Overdrive Gtr XG
    30|5417 DistortionGtr XG
    31|5417 Gtr Harmonic XG
    32|5417 Acoustic Bass XG
    33|5417 Finger Bass XG
    34|5417 Picked E.Bass XG
    35|5417 Fretless Bass XG
    36|5417 Slap Bass 1 XG
    37|5417 Slap Bass 2 XG
    38|5417 Synth Bass 1 XG
    39|5417 Synth Bass 2 XG
    40|5417 Violin XG
    41|5417 Viola XG
    42|5417 Cello XG
    43|5417 Contrabass XG
    44|5417 Tremolo Str. XG
    45|5417 Pizzicato Str.XG
    46|5417 Harp XG
    47|5417 Timpani XG
    48|5417 Strings Ens.1 XG
    49|5417 Strings Ens.2 XG
    50|5417 Synth Strings1XG
    51|5417 Synth Strings2XG
    52|5417 Choir Aahs XG
    53|5417 Voice Oohs XG
    54|5417 Synth Voice XG
    55|5417 Orchestra Hit XG
    56|5417 Trumpet XG
    57|5417 Trombone XG
    58|5417 Tuba XG
    59|5417 Muted Trumpet XG
    60|5417 French Horn XG
    61|5417 Brass Section XG
    62|5417 Synth Brass 1 XG
    63|5417 Synth Brass 2 XG
    64|5417 Soprano Sax XG
    65|5417 Alto Sax XG
    66|5417 Tenor Sax XG
    67|5417 Baritone Sax XG
    68|5417 Oboe XG
    69|5417 English Horn XG
    70|5417 Bassoon XG
    71|5417 Clarinet XG
    72|5417 Piccolo XG
    73|5417 Flute XG
    74|5417 Recorder XG
    75|5417 Pan Flute XG
    76|5417 Blown Bottle XG
    77|5417 Shakuhachi XG
    78|5417 Whistle XG
    79|5417 Ocarina XG
    80|5417 Lead Square XG
    81|5417 Lead Saw XG
    82|5417 Calliope XG
    83|5417 Chiff XG
    84|5417 Charang XG
    85|5417 Voice Lead XG
    86|5417 Fifths Lead XG
    87|5417 Bass & Lead XG
    88|5417 New Age Pad XG
    89|5417 Warm Pad XG
    90|5417 Polysynth XG
    91|5417 Choir Pad XG
    92|5417 Bowed Glass XG
    93|5417 Metallic Pad XG
    94|5417 Halo Pad XG
    95|5417 Sweep Pad XG
    96|5417 Ice Rain XG
    97|5417 Soundtrack XG
    98|5417 Crystal XG
    99|5417 Atmosphere XG
    100|5417 Brightness XG
    101|5417 Goblins XG
    102|5417 Echo Drops XG
    103|5417 Star Theme XG
    104|5417 Sitar XG
    105|5417 Banjo XG
    106|5417 Shamisen XG
    107|5417 Koto XG
    108|5417 Kalimba XG
    109|5417 Bag Pipes XG
    110|5417 Fiddle XG
    111|5417 Shanai XG
    112|5417 Tinkle Bell XG
    113|5417 Agogo XG
    114|5417 Steel Drums XG
    115|5417 Woodblock XG
    116|5417 Taiko Drum XG
    117|5417 Melodic Tom XG
    118|5417 Synth Drum XG
    119|5417 ReverseCymbalXG
    120|5417 Gtr FretNoise XG
    121|5417 Breath Noise XG
    122|5417 Seashore XG
    123|5417 Bird Tweet XG
    124|5417 Telephone XG
    125|5417 Helicopter XG
    126|5417 Applause XG
    127|5417 Gun Shot XG
    @0.1
    0|5417 AcousticPiano KP
    1|5417 Bright Piano KP
    2|5417 E.Grand Piano KP
    3|5417 Honky-Tonk KP
    4|5417 E. Piano 1 KP
    5|5417 E. Piano 2 KP
    6|5417 Harpsichord KP
    7|5417 Clav KP
    11|5417 Vibraphone KP
    12|5417 Marimba KP
    @0.3
    48|5417 Stereo Stringx
    49|5417 StereoSlwStrings
    52|5417 Stereo Choir
    @0.6
    39|5417 Mellow Syn Bass
    60|5417 French Horn Solo
    80|5417 Square Lead
    81|5417 Sawtooth Lead
    @0.8
    40|5417 Slow Atk Violin
    44|5417 Slw Tremolo Str.
    48|5417 Slw Atk Strings
    49|5417 SlwLegatoStrings
    80|5417 LM Square
    81|5417 Thick Sawtooth
    102|5417 Echoes
    @0.12
    39|5417 Sequenced Bass
    62|5417 Quack Brass
    98|5417 Synth Drum Comp.
    @0.14
    98|5417 Popcorn
    102|5417 Echo Pan X
    @0.16
    24|5417 Nylon Guitar 2X
    25|5417 Steel Guitar X
    52|5417 Choir Aahs 3
    56|5417 Trumpet 2
    58|5417 Tuba 2
    87|5417 Big & Low
    89|5417 Thick Pad
    @0.17
    56|5417 Brite Trumpet
    89|5417 Soft Pad
    @0.18
    0|5417 Mellow Gr. Piano
    4|5417 Mellow EP1
    26|5417 Mellow Guitar
    33|5417 Finger Dark
    38|5417 Syn. Bass Dark
    39|5417 Click Synth Bass
    57|5417 Warm Trombone
    63|5417 Soft Brass
    80|5417 Hollow
    81|5417 Dynamic Sawtooth
    89|5417 Sine Pad X
    98|5417 Tiny Bells
    99|5417 Warm Atmosph.
    @0.19
    39|5417 Synth Bass Dark
    80|5417 Shroud
    81|5417 Digital Saw
    99|5417 Hollow Release
    @0.20
    38|5417 Fast Reso. Bass
    62|5417 Res. Synth Brass
    81|5417 Big Lead
    95|5417 Shwimmer
    @0.24
    17|5417 70’s Perc. Organ
    38|5417 Acid Bass
    48|5417 Arco Stringx
    62|5417 Poly Brass
    81|5417 Heavy Synth
    85|5417 Synth Aahs
    @0.25
    6|5417 Harpsichord HP
    24|5417 Nylon Guitar 3X
    81|5417 Wasp Synth
    @0.27
    7|5417 Clav. Wah Dyn.
    33|5417 Flange Bass
    36|5417 Resonant Slap
    50|5417 Reso Strings
    62|5417 Synth Brass 4 X
    95|5417 Converge
    97|5417 Prologue
    @0.28
    34|5417 Muted Pick Bass
    105|5417 Muted Banjo
    @0.32
    2|5417 E. Grand Detuned
    4|5417 Chorus EP 1
    5|5417 Chorus EP 2
    16|5417 Detuned Drawbar
    17|5417 ChorusPerc.Organ
    19|5417 Church Organ 3
    21|5417 Accord. It.
    22|5417 Soft Harmonica
    26|5417 Jazz Man Amp
    27|5417 Chorus El.Gtr
    35|5417 Fretless Bass B
    36|5417 Punch Thumb Bass
    39|5417 Smooth Syn. Bass
    52|5417 Mellow Choir
    60|5417 Warm French Horn
    62|5417 Jump Brass X
    104|5417 Detuned Sitar
    @0.33
    5|5417 FM EP Hard
    16|5417 60’s Draw.Org. 1
    17|5417 Lite Organ
    35|5417 Fretless Det.
    @0.34
    5|5417 FM Legend EP
    16|5417 60’s Organ X
    35|5417 Fretless Soft
    @0.35
    6|5417 Harpsi Octave
    15|5417 Dulcimer Octave
    16|5417 70’s DB Org. 1
    19|5417 Church Organ 2
    25|5417 12 Strings Gtr X
    38|5417 Clav. Bass
    48|5417 60’s Strings X
    55|5417 Orchestra Hitx
    61|5417 Tpt&Tbn Section
    86|5417 Big Five
    98|5417 Round Glocken.
    104|5417 Octave Sitar
    @0.36
    16|5417 Drawbar Org. 3
    @0.37
    16|5417 Drawbar 5th
    17|5417 Percussive Org X
    60|5417 Horn Orchestra
    @0.38
    16|5417 Even Bar Org.
    @0.40
    0|5417 Piano Strings
    2|5417 Layered E.Grand1
    4|5417 Hard El. Piano
    5|5417 FM Phase EP
    16|5417 Organ 16+2’2/3
    19|5417 Notre Dame
    20|5417 Puff Organx
    25|5417 Nylon plus Steel
    28|5417 Funk Cut Guitar
    30|5417 Feedback DistGt1
    32|5417 Jazz Rhythm
    33|5417 FngBass&DstGuit.
    38|5417 Techno Bass
    39|5417 Modular Syn Bass
    44|5417 Suspense Strings
    46|5417 Yang Chin X
    48|5417 Orchestra
    49|5417 Warm Strings
    52|5417 Choir Strings
    54|5417 Synth Voix
    61|5417 Brass Section 3
    63|5417 Synth Brass X
    65|5417 Sax Section
    66|5417 BreathyTenorSax
    81|5417 Pulse Saw
    98|5417 Glocken. Chimes
    99|5417 Nylon El. Piano
    @0.41
    0|5417 Piano Dream
    2|5417 Layered E.Grand2
    5|5417 Dx & Analog
    25|5417 SteelGtrWithBody
    28|5417 Muted Steel Gtr
    30|5417 Feedback DistGt2
    39|5417 DX Bass
    48|5417 Orchestra 2
    49|5417 Kingdom
    54|5417 Choral
    61|5417 Hit Brass
    63|5417 Choir Brass
    66|5417 Soft Tenor Sax
    81|5417 Dr. Lead
    98|5417 Clear Bells
    @0.42
    5|5417 FM Koto EP
    48|5417 TremoloOrchestra
    61|5417 Mellow Brass
    98|5417 Chorus Bells
    @0.43
    24|5417 Nylon & Harm. V.
    28|5 Funk Guitar|417 Funk Guitar 2
    29|5417 Guitar Nip
    33|5417 FingerSlapBass V
    37|5417 Velo. Sw. Slap
    65|5417 HyperAltoSax
    @0.45
    4|5417 Vel. X-Fade EP 1
    5|5417 Vel. X-Fade EP 2
    11|5417 Hard Vibraphone
    28|5417 Jazz Boy
    32|5417 Ac. Bass V.
    33|5417 Finger Bass X
    48|5417 Velocity Strings
    62|5417 AnaVel Brass 1
    63|5417 AnaVel Brass 2
    81|5417 Velocity Lead
    96|5417 Clav. Pad
    @0.64
    4|5417 60’s El. Piano 1
    7|5417 Pulse Clav X
    10|5417 Orgel Bell
    12|5417 Sin Marimba
    16|5417 Organ Bass Dance
    18|5417 Rotary Organ V.
    19|5417 Organ Flute
    23|5 Tango Accord.2|417 TangoAccordion 2
    38|5417 Orbiter Bass
    39|5417 X Wire Bass
    49|5417 70’s Strings
    50|5417 Synth Strings 4
    54|5417 Analog Voix
    55|5417 Impact
    62|5417 AnaLog Brass 1
    63|5417 AnaLog Brass 2
    66|5 Classic Tenor Sax|417 Tenor Sax 2
    80|5417 Mellow
    83|5417 Rubby
    84|5417 Distorted Lead
    85|5417 Vox Lead
    87|5417 Fat & Perky
    88|5417 Fantasy
    89|5417 Horn Pad
    90|5417 Poly Pad 800
    91|5417 Heaven Mod
    92|5417 Glacier
    93|5417 Tine Pad
    95|5417 Polar Pad
    96|5417 Harmo. Rain
    97|5417 Ancestral Clouds
    98|5417 Synth Mallet X
    99|5417 Nylon Harp
    100|5417 Fantasy Bells
    101|5417 Goblin Synth
    102|5417 Echo Bell X
    103|5417 Starz
    117|5417 Melodic Tom 3
    118|5417 Analog Tom
    @0.65
    7|5417 Pierce Clav
    16|5417 70’s DB Org. 2
    18|5417 Slow Rotary
    19|5417 Trem. Org. Flute
    31|5417 Gtr Feedback
    33|5417 Modulated Bass
    38|5417 Xquare Bass
    49|5417 Strings 3
    50|5417 Synth Strings 5
    80|5417 Solo Sine
    82|5417 Pure Lead
    84|517 Wire Lead X|4 Wire Lead
    87|5417 Soft Whirl
    89|5417 Rotary Strings
    90|5417 Click Pad
    93|5417 Pan Pad
    96|5417 African Wind
    98|5417 Soft Crystal
    99|5417 Harp Vox
    101|5417 Creeper
    102|5417 Big Pan
    117|5417 Real Tom
    118|5417 Electric Perc.
    @0.66
    16|5417 Cheezy Organ
    18|5417 Fast Rotary
    31|5417 Gtr Harmonic
    38|5417 Rubber Bass
    80|5417 Sine Lead
    90|5417 Analog Pad
    91|5417 Itopia
    95|5417 Celestial
    96|5417 Carib
    98|5417 LoudGlockenspiel
    99|5417 Atmosphere Pad
    101|5417 Ring Pad
    102|5 Synth Piano 2|417 Synth Piano
    117|5417 Rock Tom
    @0.67
    16|5417 Drawbar Org Perc
    90|5417 Square Pad X
    91|5417 C.C. Pad
    98|5417 Xmas Bell
    99|5417 Planet
    101|5417 Ritual
    102|5417 Creation
    @0.68
    98|5417 Vibe Bells
    101|5417 To Heaven
    102|5417 Star Dust
    @0.69
    98|5417 Digital Bells
    102|5417 Pan Reso X
    @0.70
    98|5417 Air Bells
    101|5417 Night
    @0.71
    98|5417 Bell Harp
    101|5417 Glisten
    @0.72
    98|5417 Gamelimba
    @0.96
    14|5417 Church Bells
    15|5417 Cimbalom
    24|5417 Ukulele X
    25|5417 Mandolin X
    35|5417 Synth Fretless
    38|5417 Hammer Bass
    81|5417 Sequenced Analog
    100|5417 Smokey
    101|5417 Bell Choir X
    105|5417 Rabab
    107|5417 Taisho-Kin
    112|5417 Bonang
    115|5417 Castanex
    116|5417 Gran Cassa
    @0.97
    12|5417 Balimba
    14|5417 Carillonx
    15|5417 Santur 2
    35|5417 Smooth Fretless
    104|5417 Tamboura
    105|5417 Gopichant
    107|5417 Kanoun X
    112|5417 Altair
    114|5417 Glass Percussion
    @0.98
    12|5417 Log Drum X
    105|5417 Oud 3
    112|5417 Gamelal Gongs
    114|5417 Thai Bells
    @0.99
    112|5417 St.GamelanGongs
    @0.100
    112|5417 Rama Cymbal
    @0.101
    112|5417 Asian Bells
    @120.0
    0|54173960 Standard Kit GM
    1|5417 Standard Kit 2|3960 Standard Kit RX2
    2|5417 Standard Kit 3|3960 Standard Kit RX3
    3|5417 Ambient Kit|3960 Ambient Kit RX
    4|5417 Pop Std. Kit 3|3960 Pop Std. Kit RX
    5|5417 Standard Kit 1|3960 Standard Kit RX1
    6|5417 Standard Kit 4|3960 Standard Kit RX4
    7|5417 Standard Kit 5|3960 Standard Kit
    8|54173960 Room Kit GM
    9|54173960 HipHop Kit 1
    10|54173960 Jungle Kit
    11|54173960 Techno Kit 1
    12|54173960 Room Kit 2
    13|5417 HipHop Kit 3|3960 HipHop Kit 2
    14|5417 Techno Kit 4|3960 Techno Kit 2
    15|54173960 Techno Kit 3
    16|54173960 Power Kit GM
    17|5417 Power Kit 4|3960 Power Kit 2
    18|5417 Power Kit 1|3960 Power Kit RX1
    19|5417 Power Kit 2|3960 Power Kit RX2
    20|54173 Power Kit 1 Amb
    21|54173 Power Kit 2 Amb
    22|5417 Rock Kit 2 Amb|3 Rock Kit Amb
    23|54173 Gate Kit Amb
    24|54173960 Electro Kit GM
    25|54173960 Analog Kit GM
    26|5417 House Kit 3|3960 House Kit 1
    27|5417 House Kit 4|3960 House Kit 2
    28|5417 House Kit 5|3960 House Kit 3
    29|5417 Dance Kit Remix
    30|5417 House Kit 1|3960 House Kit RX1
    31|5417 House Kit 2|3960 House Kit RX2
    32|54173960 Jazz Kit GM
    33|5417 Jazz Kit 1|3960 Jazz Kit RX1
    34|5417 Jazz Kit 2|3960 Jazz Kit RX2
    35|5417 Jazz Kit 3|3960 Jazz Kit RX3
    36|541 Jazz Kit 3 Amb|7 Jazz Kit 2 Amb|3 Jazz Kit 1 Amb
    37|541 Jazz Kit 4 Amb|7 Jazz Kit 3 Amb|3 Jazz Kit 2 Amb
    38|54173 Lounge Kit Amb
    39|54173 Cool Kit Amb
    40|54173960 Brush Kit GM
    41|5417 Brush Kit 5|3960 Brush Kit 2
    42|5417 Brush Kit 1|3960 Brush Kit RX1
    43|5417 Brush Kit 2|3960 Brush Kit RX2
    44|5417 Brush Kit 3|3960 Brush Kit RX3
    45|541 Brush Kit 2 Amb|73 Brush Kit 1 Amb
    46|541 Brush Kit 3 Amb|73 Brush Kit 2 Amb
    48|54173960 Orchestra Kit GM
    49|54173960 Orchestra Kit
    50|54173960 Bdrum&Sdrum Kit
    51|54173960 Arabian Kit 1
    52|5417 Pop Kit 1 Amb
    53|5417 Funk Kit 1 Amb
    54|5 Vintage Kit 1 Amb|417 VintageKit 1 Amb
    55|5417 Rock Kit 1 Amb
    56|54173960 SFX Kit GM
    57|54173960 SFX Kit 2
    58|541739 Synth Kit 2|60 Synth Kit
    59|541739 Synth Kit 1
    60|54173960 SFX Kit 1
    61|5417 Synth Kit 3
    62|5417 Jazz Kit 1 Amb
    63|5417 Trance Kit
    64|5 Percussion Kit 1|4173960 Percussion Kit
    65|5 Latin Perc Kit 1|4173960 Latin Perc.Kit 1
    66|5 Trinity Perc Kit|4173960 Trinity Perc.Kit
    67|5 i30 Perc Kit|4173960 i30 Perc. Kit
    68|5 Latin Perc Kit 2|4173960 Latin Perc.Kit 2
    69|5 Standard Perc Kit|4173960 Standard PercKit
    70|54 Pop Kit 2 Amb
    71|54 Pop Kit 3 Amb
    72|5417 HipHop Kit 2|3960 HipHop Kit RX
    73|5417 Techno Kit 2|3960 Techno Kit RX
    74|5417 Dance Kit|3960 Dance Kit RX
    75|5417 Electro Kit 1|3960 Electro Kit RX1
    76|5417 Electro Kit 2|3960 Electro Kit RX2
    77|5417 Groove Kit|3 Groove Kit RX
    78|5417 Drum & FX Kit 1
    79|5417 Drum & FX Kit 2
    80|54173 Room Kit Amb
    81|54173 Real Kit 1 Amb
    82|54173 Real Kit 2 Amb
    83|541 Jazz Kit 2 Amb
    84|541 Brush Kit 1 Amb
    85|5 Jazz Kit Pro 1 RR
    86|5 Jazz Kit Pro 2 RR
    87|5 Fusion Kit Pro RR
    88|54 Pop Kit 4 Amb|173 Pop Kit Amb
    89|54173960 Pop Std. Kit 1
    90|54173960 Pop Std. Kit 2
    93|54173 Standard Kit Amb
    94|5 Vintage Kit 2 Amb|417 VintageKit 2 Amb|3 Vintage Kit Amb
    95|5417 Studio Kit|3 Studio Kit RX
    96|54173960 Elektro Kit 1
    97|54173960 Elektro Kit 2
    98|541 Slice FX Kit
    99|5 Slice Kit 1
    100|5 Pop Kit 1 RR
    101|5 Pop Kit 2 RR
    102|5 Pop Kit Pro 1 RR
    103|5 Pop Kit Pro 2 RR
    104|5 Gospel Kit Pro RR
    105|5 Jazz Kit 1 RR
    106|5 Fusion Kit RR
    107|5 Analog Kit 1
    108|5 Elektronic Kit
    109|5 Slice Kit 2
    110|5 Slice Kit 3
    111|5 Slice Kit 4
    112|5 FX Kit
    113|5 Dub&Moomba Kit
    114|5 Percussion Kit 2
    115|5 Brazil Perc Kit|4 Braz. Perc. Kit
    117|54173960 Arabian Kit 2
    118|54173960 Turkish Kit
    119|5 Oriental Perc Kit|4173960 Oriental PercKit
    120|54173960 Room Kit 1
    121|5417 Power Kit 3|3960 Power Kit 1
    122|5417 Electro Kit 3|3960 Electro Kit
    123|5 Analog Kit 2|4173960 Analog Kit
    125|5417 Brush Kit 4|3960 Brush Kit 1
    @121.0
    0|54173960 AcousticPiano GM
    1|54173960 Bright Piano GM
    2|54173960 E.Grand Piano GM
    3|54173960 Honky-Tonk GM
    4|54173960 E. Piano 1 GM
    5|54173960 E. Piano 2 GM
    6|54173960 Harpsichord GM
    7|54173960 Clav GM
    8|54173960 Celesta GM
    9|54173960 Glockenspiel GM
    10|54173960 Music Box GM
    11|54173960 Vibraphone GM
    12|54173960 Marimba GM
    13|54173960 Xylophone GM
    14|54173960 Tubular Bell GM
    15|54173960 Dulcimer GM
    16|54173960 Drawbar Org GM
    17|54173960 Perc.Organ GM
    18|54173960 Rock Organ GM
    19|54173960 Church Organ GM
    20|54173960 Reed Organ GM
    21|54173960 Accordion GM
    22|54173960 Harmonica GM
    23|54173960 Tango Accord.GM
    24|54173960 Nylon Guitar GM
    25|54173960 Steel Guitar GM
    26|54173960 Jazz Guitar GM
    27|54173960 Clean Guitar GM
    28|54173960 Muted Guitar GM
    29|54173960 Overdrive Gtr GM
    30|5417 DistortionGtr GM|3960 Distortion GtrGM
    31|54173960 Gtr Harmonic GM
    32|54173960 Acoustic Bass GM
    33|54173960 Finger Bass GM
    34|54173960 Picked E.Bass GM
    35|54173960 Fretless Bass GM
    36|54173960 Slap Bass 1 GM
    37|54173960 Slap Bass 2 GM
    38|54173960 Synth Bass 1 GM
    39|54173960 Synth Bass 2 GM
    40|54173960 Violin GM
    41|54173960 Viola GM
    42|54173960 Cello GM
    43|54173960 Contrabass GM
    44|54173960 Tremolo Str. GM
    45|54173960 Pizzicato Str.GM
    46|54173960 Harp GM
    47|54173960 Timpani GM
    48|54173960 Strings Ens.1 GM
    49|54173960 Strings Ens.2 GM
    50|54173960 Synth Strings1GM
    51|54173960 Synth Strings2GM
    52|54173960 Choir Aahs GM
    53|54173960 Voice Oohs GM
    54|54173960 Synth Voice GM
    55|54173960 Orchestra Hit GM
    56|54173960 Trumpet GM
    57|54173960 Trombone GM
    58|54173960 Tuba GM
    59|54173960 Muted Trumpet GM
    60|54173960 French Horn GM
    61|54173960 Brass Section GM
    62|54173960 Synth Brass 1 GM
    63|54173960 Synth Brass 2 GM
    64|54173960 Soprano Sax GM
    65|54173960 Alto Sax GM
    66|54173960 Tenor Sax GM
    67|54173960 Baritone Sax GM
    68|54173960 Oboe GM
    69|54173960 English Horn GM
    70|54173960 Bassoon GM
    71|54173960 Clarinet GM
    72|54173960 Piccolo GM
    73|54173960 Flute GM
    74|54173960 Recorder GM
    75|54173960 Pan Flute GM
    76|54173960 Blown Bottle GM
    77|54173960 Shakuhachi GM
    78|54173960 Whistle GM
    79|54173960 Ocarina GM
    80|54173960 Lead Square GM
    81|54173960 Lead Saw GM
    82|54173960 Calliope GM
    83|54173960 Chiff GM
    84|54173960 Charang GM
    85|54173960 Voice Lead GM
    86|54173960 Fifths Lead GM
    87|54173960 Bass & Lead GM
    88|54173960 New Age Pad GM
    89|54173960 Warm Pad GM
    90|54173960 Polysynth GM
    91|54173960 Choir Pad GM
    92|54173960 Bowed Glass GM
    93|54173960 Metallic Pad GM
    94|54173960 Halo Pad GM
    95|54173960 Sweep Pad GM
    96|54173960 Ice Rain GM
    97|54173960 Soundtrack GM
    98|54173960 Crystal GM
    99|54173960 Atmosphere GM
    100|54173960 Brightness GM
    101|54173960 Goblins GM
    102|54173960 Echo Drops GM
    103|54173960 Star Theme GM
    104|54173960 Sitar GM
    105|54173960 Banjo GM
    106|54173960 Shamisen GM
    107|54173960 Koto GM
    108|54173960 Kalimba GM
    109|54173960 Bag Pipes GM
    110|54173960 Fiddle GM
    111|54173960 Shanai GM
    112|54173960 Tinkle Bell GM
    113|54173960 Agogo GM
    114|54173960 Steel Drums GM
    115|54173960 Woodblock GM
    116|54173960 Taiko Drum GM
    117|54173960 Melodic Tom GM
    118|54173960 Synth Drum GM
    119|54173960 ReverseCymbalGM
    120|54173960 Gtr FretNoise GM
    121|54173960 Breath Noise GM
    122|54173960 Seashore GM
    123|54173960 Bird Tweet GM
    124|54173960 Telephone GM
    125|54173960 Helicopter GM
    126|54173960 Applause GM
    127|54173960 Gun Shot GM
    @121.1
    0|54173960 Ac. Piano Wide
    1|54173960 Bright PianoWide
    2|54173960 E. Grand Wide
    3|54173960 Honky Wide
    4|54173960 Detuned EP 1
    5|54173960 Detuned EP 2
    6|54173960 Harpsi OctaveMix
    7|54173960 Pulse Clav
    8|54173960 Celesta
    9|54173960 Sistro
    10|54173960 Orgel
    11|54173960 Vibraphone Wide
    12|54173960 Marimba Wide
    13|54173960 Xylophone
    14|54173960 Church Bell
    15|54173960 Santur
    16|5417960 Det. Drawbar Org|3 Det.Drawbar Org
    17|54173960 Det. Perc. Organ
    18|54173960 BX3 Rock 2 V.
    19|54173960 Church Oct. Mix
    20|54173960 Puff Organ
    21|54173960 Accordion 2
    22|54173960 Sweet Harmonica
    23|5 Tango Accordion 2|417 Fisa Tango|3960 Fisa Tango!
    24|5 Ukulele 2|4173960 Ukulele
    25|54173960 12 Strings Gtr
    26|54173960 Pedal Steel Gtr
    27|54173960 Det.Clean El.Gtr
    28|54173960 Funky Cut El.Gtr
    29|54173960 Guitar Pinch
    30|54173960 Feedback DistGtr
    31|54173960 Guitar Feedback
    32|54173960 Ac. Bass Buzz
    33|54173960 Finger Slap Bass
    34|5417 Picked E. Bass 2|3960 Picked E.Bass 1
    35|5 Fretless Bass 4|4173960 Fretless Bass 1
    36|5417 Super Bass 2|3960 Super Bass 1
    37|5 Thumb Bass 1|4173960 Thumb Bass
    38|54173960 Synth Bass Warm
    39|54173960 SynthBass Attack
    40|54173960 Slow Att. Violin
    41|5 Viola 4|4173960 Viola Expr.
    42|54173960 Cello
    43|5417 Class.Contrabs|3960 Class.Contrabass
    44|5 Tremolo Strings 2|4173960 Tremolo Strings
    45|54173960 Pizz. Ensemble
    46|54173960 Yang Chin
    47|5417960 Timpani
    48|54173960 Strings & Brass
    49|54173960 Sweeper Strings
    50|54173960 Synth Strings 3
    51|5 Synth Strings 3|4173960 Synth Strings 2
    52|54173960 Choir Aahs 2
    53|54173960 Humming
    54|54173960 Analog Voice
    55|54173960 Bass Hit Plus
    56|54173960 Dark Trumpet
    57|54173960 Trombone 2
    58|5 Oberkr Tuba|4173960 Oberkr. Tuba
    59|5 Mute Trumpet 7|4173960 Muted Trumpet 2
    60|54173960 FrenchHorn Warm
    61|54173960 Brass Section 2
    62|54173960 Synth Brass 3
    63|54173960 Synth Brass 4
    64|54173960 Sweet Soprano 3
    65|5417 Breathy Alto 1|3960 Alto Breath
    66|541739 Tenor Sax Noise1|60 Tenor SaxNoise1
    67|54173960 Baritone Growl
    68|5 Oboe 3|4173960 Double Reed
    69|54173960 English Horn
    70|5 Bassoon 2|4173960 Bassoon
    71|54173960 Jazz Clarinet
    72|54173960 Small Orchestra
    73|54173960 Jazz Flute Expr.
    74|5 Recorder 2|4173960 Recorder 1
    75|54173960 Kawala
    76|54173960 Blown Bottle
    77|54173960 Old Shakuhachi
    78|5417 Whistle Sine|3960 Whistle
    79|54173960 Ocarina
    80|54173960 Lead Square 2
    81|54173960 Lead Saw 2
    82|54 Landscape
    83|541739 Chiff Touch Pad
    84|54173960 Wire Lead
    85|54173960 Ether Voices
    86|54173960 Crimson 5ths
    87|54173960 Lead Soft Wrl
    88|54173960 Virtual Traveler
    89|54173960 Sine Pad
    90|54173960 Reso Sweep
    91|54173960 Itopia Pad
    92|5 Blender Pad|4 Blender
    93|5 Cosmic Pad|4173960 Cosmic
    94|5 Tine EP & Pad|417 E. Piano Halo
    95|54173960 Astral Dream
    96|54173960 Motion Ocean
    97|5 Air Clouds Pad|4173960 Air Clouds
    98|5 Synth Mallets 4|4173960 Synth Mallet
    99|541739 Bengione
    100|54173960 Lonely Spin
    101|54173960 Motion Raver
    102|54173960 Echo Bell
    103|5 Space Trail Pad|41739 Space Trailer
    104|5 Sitar 4|4173960 Sitar 2
    105|54173960 Banjo Key Off
    106|541 Berimbau Rel.DNC
    107|54173960 Taisho Koto
    108|54173960 Kalimba 2
    109|54173960 War Pipes
    110|54173960 Fiddle
    111|54173960 Zurna 2
    112|5 Gamelan Bells|4173960 Gamelan
    114|5 Steel Drum|4173960 Warm Steel
    115|54173960 Castanets
    116|54173960 Concert BassDrum
    117|54173960 Melodic Tom 2
    118|54173960 Rhythm Box Tom
    119|54173960 Dragon Gong
    120|54173960 Guitar Cut Noise
    121|54173960 Flute Key Click
    122|54173960 Rain
    123|54173960 Dog
    124|54173960 Telephone 2
    125|54173960 Car Engine
    126|54173960 Laughing
    127|54173960 Machine Gun
    @121.2
    0|54173960 Ac. Piano Dark
    1|54173960 Piano Pad 1
    2|5 M1 Piano 2|4173960 M1 Piano
    3|5 Honky-Tonk Piano1|417 Honky-Tonk|39 Honky-Tonk RX
    4|54173960 EP 1 Veloc. Mix
    5|54173960 EP 2 Veloc. Mix
    6|54173960 Harpsi Wide
    7|5417 Clav Wah|3960 Clav Wah RX
    9|54173960 Glockenspiel
    10|54173960 Music Box
    11|54173960 Vibraphone 1
    12|54173960 Marimba Key Off
    13|5 Xylophone Y-
    14|54173960 Carillon
    15|5 Cymbalon DNC
    16|5417 It. 60’s Organ|3960 It. 60's Organ
    17|5 Perc.Organ 2|4 Percussive Org. 2|17 Percussive Org 2|3960 Perc. Organ 2
    18|54173960 Killer B
    19|54173960 Detuned Church
    20|54173960 Small Pipe
    21|54173960 Akordeon
    22|5439 Harmonica|1760 Harmonica 3
    23|5 Acc 2 16’ + 8’|417 Accordion 16,8’|3960 Accordion 16,8'
    24|54173960 Nylon Key Off
    25|541739 Mandolin|60 Mandoln
    26|54173960 Club Jazz Gtr 1
    27|54173960 Mid Tone Gtr
    28|54173960 Mute Vel. El.Gtr
    29|54173960 Soft Overdrive
    30|54173960 Dist. Rhythm Gtr
    31|54173960 E.Gtr Harmonics
    32|5 Bass & Ride|4 Bass & Ride 1|173960 Bass & Ride 2
    33|5 Finger E.Bass 7|417 Finger E.Bass 3|3960 Finger E.Bass 1
    34|5 Pick Bass|417 Picked E. Bass 1|3960 Picked E.Bass 2
    35|5 Fretless Bass 5|4173960 Fretless Bass 2
    36|5 Thumb Bass 2|417 Super Bass 1|3960 Super Bass 2
    37|54173960 Dyna Bass
    38|54173960 Synth Bass Reso
    39|54173960 SynthBass Rubber
    40|541739 Violin Expr. 2|60 Violin Expr. 1
    41|54173960 Violin & Viola
    42|5 Cello 3|4 Real Cello
    43|5 Double Bass 3|4 Real Contrabass
    44|5 Tremolo Strings|4 Real Tremolo
    45|5 PizzicatoStrings2|4173960 Pizz. Section
    46|5 Harp|4173960 Classic Harp
    48|5417 60’s Strings|3960 60's Strings
    49|54173960 Full Strings
    50|5 Analog Strings|4173960 Analog Strings 2
    52|5 Ooh Voices 2|4173960 Ooh Voices
    53|54173960 Doolally
    54|54173960 Vocalesque
    55|54173960 6th Hit
    56|54173960 Trumpet Overb.
    57|54173960 Bright Trombone
    58|5 Tuba 1|4173960 Tuba Gold
    59|5 Wah Trumpet 2|4173960 Wah Trumpet
    60|54173960 French Section
    61|54173960 Tight Brass 3
    62|54173960 Analog Brass 1
    63|54173960 Analog Brass 2
    64|54173960 Soprano Pro
    65|5 Sax Ensemble 2|4173960 Sax Ensemble
    66|54173960 Soft Tenor
    67|54173960 Breathy Baritone
    68|541739 Classic Oboe
    70|5 Bassoon 1 DNC|4 Bassoon DNC
    71|5 G Clarinet|4173960 Clarinet G
    72|54173960 Nay
    73|54173960 Flute Switch
    74|5 Recorder 3|4173960 Recorder 2
    75|5417 Pan Flute 1 DNC|39 Panflute 1 DNC
    77|5 Shakuhachi 1|4173960 Shakuhachi
    78|5417 Breathy Whistle|3960 Whistle Breathe
    80|54173960 Lead Sine
    81|54173960 Lead Saw & Pulse
    83|5 Mini Temple
    84|54173960 Synchro City
    85|54173960 Cyber Choir
    86|5 Mini AquaT
    87|54173960 Electro Lead
    88|54173960 Arp Angeles
    89|54173960 Master Pad
    90|54173960 Sky Watcher
    91|5 Fresh Air 1 Pad|4173960 Fresh Air 1
    92|5 Triangular Layer
    93|5417 80’s Pop Synth|3960 80's Pop Synth
    94|5 Dune Pad
    95|5 Meditative Pad|4173960 Meditate
    96|54173960 Caribbean
    97|54173960 Reso Down
    98|5 Synth Bells|4173960 Vs Bell Boy
    99|541739 Pisco Pad
    100|54173960 Synth Ghostly
    101|54173960 Digi Ice Pad
    102|54173960 Echo Pan
    103|5 Sci-Fi Pad
    104|5 Sitar 2|4173960 Sitar Tambou
    105|54173960 Oud 2
    106|541 Berimbau DNC
    107|54173960 Kanoun 2
    108|54173960 Kalimba 1
    109|5 Uillean Pipes|4173960 Uillean BagPipes
    111|54173960 Hichiriki
    112|54173960 Bali Gamelan
    114|5 Synth Mallets 1|417 Metallic Syn Seq
    115|54173960 Castanets Plus
    117|54173960 Reverse Tom
    118|54173960 Electric Drum
    119|54173960 Reverse Cymbal
    120|54173960 Ac. Bass String
    121|5417 Sax Breath & Key|39 Breath & Key RX
    122|54173960 Thunder
    123|54173960 Horse Gallop
    124|54173960 Door Creaking
    125|54173960 Car Stop
    126|54173960 Screaming
    127|54173960 Laser Gun
    @121.3
    0|5 German Grand Dry|4173960 Grand Piano
    1|54173960 Piano Pad 2
    2|5417 90’s Piano|3960 90's Piano
    3|541739 Ragtime Piano
    4|5417 60’s E. Piano|3960 60's E. Piano
    5|54173960 EP Legend
    6|54173960 Harpsi Key Off
    7|54173960 Clav Snap
    11|54173960 Vibraphone 2
    12|54173960 Monkey Skuls
    14|54173960 Bells
    16|54173960 Drawbar Org. 2
    17|54173960 Old Wheels
    18|54173960 Dirty B
    19|54173960 Pipe Mixture
    20|54173960 Flauto Pipes
    21|54173960 Musette 1
    22|5439 Harmonica AT 1|1760 Harmonica 1
    23|5417 Accordion16,8,4’|3960 Accordion16,8,4'
    24|54173960 Nylon Guitar 2
    25|54173960 Steel Gtr & Body
    26|54173960 Club Jazz Gtr 2
    27|5 Chorus Guitar 1|4173960 Chorus Guitar
    28|54173960 Jazz Man
    29|5417396 Crunch Gtr DNC|0 Crunch Gtr RX
    30|54173960 Joystick Gtr Y-
    31|5 Gtr Harmonic Pad
    32|5 Acoustic Bass 3|4173960 Acous. Bass Pro1
    33|5417 Finger E.Bass 4|3960 Finger E.Bass 2
    34|54173960 Stein Bass
    35|5 Fretless Bass 3|4173960 Sweet Fretless
    36|5417 FunkSlapBass RX|3960 FunkSlap Bass RX
    37|5417 DynaSlapBass RX|3960 Dyna Slap Bass
    38|54173960 Clavi Bass
    39|54173960 Attack Pulse
    40|54173960 Slow Violin
    41|5 Viola 3 DN1|4 Real Viola DN1
    42|5 Cello 1 DN2
    43|5 Double Bass 1 DN2
    45|54173960 Double Strings
    48|54173960 Stereo Strings
    49|54173960 Strings Ens. 2
    50|54173960 Analog Velve
    52|5 Ooh Voices Slow|4173960 Ooh Slow Voice
    53|54173960 Airways
    54|54173960 Vocalscape
    55|54173960 Euro Hit
    56|54173960 Mono Trumpet
    57|54173960 Hard Trombone
    58|54173960 Dynabone
    59|54173960 Mute Ensemble 1
    60|54173960 Classic Horns
    61|54173960 Glenn & Friends
    62|54173960 Jump Brass
    63|54173960 Brass Pad
    64|54173960 Sweet Soprano 1
    65|5417 Breathy Alto 2|3960 Breathy Alto Sax
    66|5417 Breathy Tenor|3960 Tenor Breath
    67|54173960 Baritone Sax Pro
    68|5 Oboe 2|417 Cool Oboe
    71|54173960 Section Winds 1
    72|54173960 Piccolo
    73|54173960 Flute Dyn. 5th
    74|5 Recorder 1
    75|5417 Pan Flute 2 DNC|39 Panflute 2 DNC
    77|5 Shakuhachi 2|41739 Shakuhachi Vel.
    78|5 Whistle 5|417 Whistle 1|396 Whistle RX1|0 Whistle RX2
    80|54173960 Old Portamento
    81|54173960 Lead Double Saw
    84|54173960 Sync Kron
    85|5 EDM Scat
    86|5 Mini Chord
    87|54173960 Rich Lead
    88|541739 Jurassic Pad
    89|54173960 Power Synth
    90|54173960 Synth Sweeper
    91|54173960 Heaven
    92|5 Bubbles Pad
    93|541739 Techno Stab DNC
    94|5 Vangelis Pad
    95|54173960 Dark Element
    96|5417960 Wave Cycle|3 Wave Cycle DNC
    97|54173960 Tinklin Pad
    98|54173960 Krystal Bell
    99|541739 Dreaming Coil
    101|54173960 VCF Modulation
    102|54173960 Band Passed
    103|5 Vintage Space Pad
    104|54173960 Indian Stars
    105|54173960 Jaw Harp
    107|5 Kanoun Tremolo 2|4173960 Kanoun Trem. 2
    109|5 Highland Bagpipes|4173960 HighlandBagPipes
    111|54173960 Zurna 1
    112|54173960 Garbage Mall
    114|5417 Dance Syn Perc
    115|5417960 Woodblock
    118|54173960 Reverse Snare
    119|54179 Incipit Noises
    120|5417 Vox Wah Chick|3960 Vox Wah Chick RX
    122|54173960 Wind
    123|54173960 Bird Tweet 2
    124|54173960 Door
    125|54173960 Car Pass
    126|54173960 Punch
    127|54173960 Explosion
    @121.4
    0|5 German Clas Grand|4173960 Classic Piano
    1|5417 Midi Grand & Pad|3960 Piano & Pad
    2|5417 2000’s Piano|3960 2000's Piano
    3|5 Saloon Piano 2|417 Saloon Piano|960 Honky-Tonk
    4|54173960 Vintage EP
    5|54173960 EP Phase
    6|5417390 Harpsi Korg|6 Harpsi KORG
    7|5417390 Sticky Clav
    12|54173960 Log Drum
    14|5 Tubular Bells|4173960 Tubular Bell
    16|54 Organ Low 2 V.|17 Organ Low V.|3960 Organ Low 1 V.
    17|5 Lower Perc Organ|4 Organ Low Pc|17 Organ Low Pc.|3960 Organ LowPc V.
    18|54173960 Classic Click
    19|54173960 Church Pipes
    20|54173960 Pipe Flute 1
    21|54173960 Musette 2
    22|5439 Harmonica AT 2|1760 Harmonica 2
    23|5 Acc 16’+8’ & Bass|417 Acc.16,8’ & Bass|3960 Acc.16,8' & Bass
    24|54173960 Nylon Bossa
    25|54173960 Steel Guitar 1
    26|54173960 Pedal Steel
    27|54173960 Vintage S. 2
    28|54173960 R&R Guitar
    29|541739 Lead Guitar DNC
    30|5417 Power Chords 2|3960 Power Chords
    32|5 Acous. Bass Pro|4173960 Acous. Bass Pro2
    33|5 Finger Bass 3|417 Finger E.Bass 2|3960 Finger E.Bass 3
    34|54173960 Bass & Guitar
    35|54173960 Dark R&B Bass1
    36|5417 SlapFingerBassRX|3960 SlapFing Bass RX
    37|54173960 Chorus Slap Bass
    38|54173960 Hammer
    39|54173960 Euro Bass
    40|5439 Violin Expr. 3|17 Violin Expr. 1|60 Violin Expr. 2
    41|5 Viola 1 DN2
    42|5 Cello 2 DN1
    43|5 Double Bass 2 DN1
    45|5 Pizzicato Strings|4 Real Pizzicato
    48|54173960 Legato Strings
    49|5 Spiccato Strings2|4173960 Spiccato Strings
    50|54173960 Odissey
    52|54173960 Take Voices 1
    53|5 Soprano Vox 2 DNC|41739 SopranoVox1 DNC
    54|54173960 Classic Vox
    55|54173960 Brass Impact
    56|54173960 Trumpet Expr.2
    57|54173960 Soft Trombone
    58|54173960 Ob.Tuba&E.Bass 1
    59|54173960 Mute Ensemble 2
    60|54173960 Horns & Ensemble
    61|54173960 Big Band Brass 2
    62|54173960 Electrik Brass
    63|54173960 Big Panner
    64|54173960 Sweet Soprano 2
    65|54173960 Alto Sax Growl
    66|54173960 Tenor Growl
    67|54173960 Baritone Sax
    68|5 Oboe 4|417 Oboe 2
    71|54173960 Section Winds 2
    73|54173960 Flute Frullato
    75|5417 Pan Flute Y-
    78|5 Whistle 4|417 Whistle 2|396 Whistle RX2|0 Whistle RX3
    80|54173960 Dance Lead
    81|54173960 Lead Seq. Analog
    84|54173960 Metallic Rez
    85|5 Formant Snap
    87|54173960 Thin Analog Lead
    88|54 Evolving Pad
    89|54173960 The Pad
    90|54173960 Super Sweep
    91|5 Pop Synth Pad|4173960 Pop Synth Pad 1
    92|5 Flutters Pad
    93|541739 Dronas Pad
    94|5 Blend Pad
    95|54173960 Mellow Pad
    96|541739 Wave-Sequence
    97|54173960 Pods In Pad
    98|54173960 Digi Bell
    99|5417 Movie Stack 1
    101|541739 Organ Stab DNC
    102|54173960 Pan Reso
    103|5 Atoms Impact 1
    104|5 Sitar 3|4173960 Indian Frets
    105|5417 Banjo|3960 Banjo RX
    107|54173960 Kanoun Mix
    109|5 Bagpipes
    111|54 Turk Fill Legato
    114|5 Synth Mallets 2|417 Wood&Metal Seq
    118|541 Slices A FX
    119|5 White Incipit
    122|54173960 Stream
    124|54173960 Scratch
    125|54173960 Car Crash
    126|54173960 Heart Beat
    127|5 Deep Noise Pad|4173960 Deep Noise
    @121.5
    0|5 German Jazz Grand|4173960 Jazz Piano
    1|5 Bright Baby Grand|417 Bright Piano|3960 Bright Piano RX
    2|54173960 Chorus Piano
    3|5 Prepared Grand 1
    4|54173960 Pro Dyno EP
    5|54173960 Syn Piano X
    6|5417 Harpsi 16’|3960 Harpsi 16' RX
    7|5417 Clav|3960 Clav RX
    12|5 Synth Mallets 3|4173960 Mallet Clock
    16|54173960 Dark Organ 2
    17|54173960 M1 Organ
    18|54173960 BX3 Rock 3 V.
    19|54173960 Full Pipes
    20|54173960 Pipe Flute 2
    21|54173960 Musette Clar.
    22|54179 Harmonica 1 DNC|36 Harmonica DNC|0 Harmonica RX
    23|5 Acc Bass|4173960 Accordion Bass
    24|54173960 Ac.Guitar KeyOff
    25|54173960 Steel 12 Strings
    26|54173960 Soft Jazz Guitar
    27|54173960 Processed E.Gtr
    28|54173960 Stra. Chime
    29|541 Strat B Ovd DNC
    30|54173960 Mute Monster
    32|54173960 DarkWoody A.Bass
    33|54173960 Stick Bass
    34|54173960 Bass Mute
    35|54173960 Dark R&B Bass2
    36|5417 SlapPickedBassRX|3960 SlapPick Bass RX
    37|54173960 The Other Slap
    38|5 SynBass Wah 3|4173960 30303 Bass
    39|5 SynBass Jungle 2|417 Jungle Reso.|3960 Jungle Rez
    40|541739 Violin Expr. DNC
    41|5 Viola 2 DN1
    48|54173960 i3 Strings
    49|5 Movie Strings 3|4173960 Movie Strings 1
    50|5 Synth Strings 1|4173960 Analog Strings 1
    52|54173960 Take Voices 2
    53|5 Soprano Vox 4 DNC|41739 SopranoVox2 DNC
    54|54173960 Dream Voice
    55|54173960 Hit in India
    56|54173960 Trumpet Pitch
    57|54173960 Pitch Trombone
    58|54173960 Ob.Tuba&E.Bass 2
    59|5 Mute Trumpet 4|4173960 Mute Trumpet
    60|5 Trumpets & Horns|41739 Trpt. & Horns
    61|54173960 Sax & Brass
    62|5 Synth Brass|4173960 Synth Brass 1
    63|54173960 Synth Brass 2
    64|541739 Soprano Sax DNC
    65|541739 Sweet Alto Sax 1|60 Sweet Alto Sax1
    66|54173960 Folk Sax
    67|5417 Baritone Sax DNC|39 JazzBaritone DNC
    68|5417 Oboe 1
    71|54173960 Clarinet Ens.
    73|54173960 Orchestra Flute
    75|5417 Pan Flute DN1
    78|5 Whistle 3 DNC|417 Whistle 2 DNC|396 Whistle DNC|0 Whistle RX1
    80|54173960 Wave Lead
    81|54173960 Power Saw
    84|54173960 Brian Sync
    85|5 Dist Ghost
    87|54173960 Express. Lead
    88|54 Far Muted Atmos.
    89|54173960 Money Pad
    90|54173960 Wave Sweep
    91|54173960 Future Pad
    92|5 Little Beetle Pad
    93|5 Intermodulations
    94|5 Blend & Sub Pad
    95|54173960 Cinema Pad
    96|5 Aerosonic Pad|41739 Aerosonic
    97|54173960 Noble Pad
    98|54173960 Moving Bell
    99|5417 Movie Stack 2
    101|5 LFO Sound BPM|4 Lfo Sound bpm
    102|54173960 Moon Cycles
    103|5 Atoms Impact 2
    104|54173960 Bouzouki
    105|54173960 Oud 1
    107|54173960 Kanoun 1
    111|54 Double Z Legato
    114|541 Shape Sound
    118|541 Slices B FX
    119|5 Sci-Fi Incipit
    122|54173960 Bubble
    124|54173960 Wind Chime
    125|54173960 Siren
    126|54173960 Footsteps
    127|5 Cinematic Impact1
    @121.6
    0|5 Grand & Vibes|4173960 Piano & Vibes
    1|5 Live Grand|417 Live Piano|9 Live Piano RX
    2|5 Upright Layer|4173960 Piano Layers
    3|5 Prepared Grand 2
    4|54173960 Pro Stage EP
    5|54173960 Stereo Dig. EP
    6|5 Harpsichord 3|417 Harpsichord 2|39 Harpsichord RX
    7|5417 Synth Clav|3960 Synth Clav RX
    12|54173960 Balaphon
    16|5417 BX3 Full|3960 BX3 Full V.
    17|5 SynBass Techno 1|4173960 Techno Org.Bass
    18|54173960 Super BX Perc.
    19|54173960 Pipe Tutti 1
    20|5417 Pianola
    21|5 Acc 1 16’ + 8’|417 Fisa 16,8’|3960 Fisa 16,8'
    22|541739 Jazz Harm. DNC
    23|54173960 Acc.Voice Change
    24|54173960 Spanish Guitar
    25|54173960 Hackbrett
    26|54173960 JazzGtr SlidePro
    27|54173960 Single Coil
    28|54173960 Clean Mute Gtr
    29|541 Strat B Ovd Mute
    30|54173960 Wet Dist. Guitar
    32|54 Bass & Ride 2|173960 Bass & Ride 1
    33|5417 Finger E.Bass 5|3960 Finger Bass 1
    34|54173960 Bass&Gtr Double
    35|541739 Woofer Pusher 2|60 Woofer Pusher
    36|54173960 Slap Bass 1
    37|54173960 Slap Bass 2
    38|54173960 30303 Square
    39|54173960 Nasty Bass
    40|541739 Conc.Violin DNC
    48|54173960 N Strings
    49|5 Movie Strings 4|4173960 Movie Strings 2
    50|5 Synth Strings 2|4173960 Synth Strings 1
    52|5 Ooh Voices|4173960 Ooh Choir
    53|5417 SopranoChoirDNC|3 Soprano Choir|9 SopranoChoir DNC
    54|5 Synth Voices Pad1|4173960 Synth Voices
    55|54173960 Wild Arp
    56|54173960 Dual Trumpets
    57|54173960 Trombone Expr. 1
    58|5 Alpine Tuba|41739 Alp Tuba
    59|5 Mute Trumpet5 DN1|4 Muted Trp.1 DN1
    60|5417 Soft Horns 3|39 Soft Horns 1
    61|54173960 Glenn & Boys
    62|541 JP8
    63|54 Vocal Brass
    64|5 Soprano Sax 2 DN1|417 Soprano Sax DN1
    65|54173960 Sweet Alto Sax 2
    66|54173960 Tenor Sax Noise2
    67|5 Baritone Sax2 DN1|417 Baritone Sax DN1
    71|54173960 Woodwinds
    73|5417 Flute & Muted|3960 Flute Muted
    78|5 Whistle 1 DN1|417 Whistle DN1
    80|54173960 Sine Wave
    81|54173960 Octo Lead
    84|54173960 Arp Twins
    85|5 Rude Talk
    87|54173960 HipHop Lead
    88|5 Pacific Sea Pad|4 Pacific Sea
    89|54173960 Dark Pad
    90|54173960 Cross Sweep
    91|54173960 Tsunami Wave
    92|5 Staples Pad
    95|54173960 Reoccuring Astra
    96|541739 My Sequencer
    97|54173960 Rave
    98|54173960 Bell Pad
    99|5417 Movie Stack 3
    101|5 Sun Sweep
    102|5 Wave Echoes Pad|4 Wave Echoes
    103|5 Atoms Sci-fi
    104|54173960 Tambra
    105|54 Banjo Thumb DNC
    107|5 Kanoun Tremolo 1|4173960 Kanoun Trem. 1
    111|54 Trpt Wave Legato
    114|5 Bang Industry 1
    119|5 Sci-fi Shifter 1
    122|5 Giungle Set
    124|5 Clock Set
    125|54173960 Train
    126|54173960 Stadium
    127|5 Cinematic Impact2
    @121.7
    0|54 Grand & Strings|173960 Piano & Strings
    1|5 Japanese Grand
    2|5 Grand & FM 2|4173960 Grand & FM Stack
    3|5 Prepared Grand 3
    4|54173960 Studio EP
    5|54173960 Classic Dig. EP
    6|5417 Harpsichord 1
    7|5 VintageClavi1DNC|4 ClassicClav1 DNC|17 Classic Clav DNC
    12|54173960 Marimba
    16|54173960 Dark Organ 1
    17|54173960 BX3 Short Decay
    18|54173960 Dirty JazzOrgan
    19|54173960 Positive Organ
    20|5 Harmonic Organ
    21|5 Acc 1 16’ + 4’|417 Fisa 16,4’|3960 Fisa 16,4'
    22|541739 Sweet Harm. DNC
    23|5 Acc 2 16’ + 4’|417 Accordion 16,4’|3960 Accordion 16,4'
    24|5417 Guitar & Strings|3960 Guitar Strings
    25|54173960 Finger Key Off
    26|5417 Jazz Gtr 2 DNC|36 Jazz Gtr DNC|9 Jazz Gtr 1 DNC|0 Jazz Gtr RX
    27|54173960 New Stra.Guitar
    28|54173960 Rhythm E.Guitar
    30|54173960 Solo Dist.Guitar
    32|54173960 Acous. Bass RX
    33|53960 Finger Bass 2|417 Finger E.Bass 1
    34|5417 Picked E. Bass 4|3960 Pick Bass 1
    35|5 Fretless Bass 6|4173960 Fretless Bass 3
    36|5 DarkSlap Bass DN1|417 Dark Bs&Slap DN1|39 Dark Bs&Slp DNC
    37|54173960 Slap Bass 3
    38|54173960 Bass Square
    39|54173960 Phat Bass
    40|541739 Real Violin DNC
    48|54173960 Arco Strings
    49|5417396 Movie Str.1 DNC|0 Movie Str.1 RX
    52|54173960 Aah Choir
    53|5 Soprano Vox 1|4 Sweet Sopr. Solo
    54|5 MouthClosed Choir|4 Closed Mouth
    55|54173960 Flip Blip
    56|54173960 Flugel Horn
    57|54173960 Trombone Expr. 2
    58|54 Euphonium
    59|5 Mute Trumpet6 DN1|4 Muted Trp.2 DN1
    60|541739 Soft Horns 2
    61|54173960 Trpts & Brass
    62|5 Pulse Brass
    64|5 Soprano Sax 1 DN2
    65|54173960 Soft Alto Sax
    66|54173960 Tenor Sax Expr.1
    67|5 Baritone Sax1 DN2
    71|54173960 Folk Clarinet
    73|54173960 Wooden Flute
    78|5 Whistle 2|417 Whistle Robin
    80|54173960 Analog Lead
    81|54173960 Seq Lead
    84|54173960 LoFi Ethnic
    85|5 Voice Lead EDM
    87|54173960 Square Bass
    88|5 Nighthawk Pad|4 Nighthawk
    89|54173960 Freedom Pad
    90|54173960 Digital PolySix
    91|54173960 Fresh Breath
    92|5 Nature Pad
    95|54173960 Vintage Sweep
    96|541739 Step Sequencer
    97|54173960 Elastick Pad
    98|54173960 Bell Choir
    99|5417 Movie Stack 4
    101|5 Wave Obsession
    102|5 Deep Snap Pad
    103|5 Sci-fi Shifter 3
    104|5 Classic Sitar|4173960 Sitar Sitar
    105|5 Banjo Fing/ThuDNC|4 Banjo Fin/Th.DNC
    107|5 Baglama 1|4173960 Ac. Baglama 1
    111|54 Syn Zurna Legato
    114|5 Bang Industry 2
    119|5 Sci-fi Shifter 2
    122|5 Water Set
    124|5 Reverse Atk Set
    125|54173960 Jetplane
    126|5417960 Footstep Walk
    127|5 Cinematic Impact3
    @121.8
    0|5 Rock Baby Grand|4173960 Rock Piano
    1|5 Japanese Classic
    2|5 Grand &Tine|4173960 G.Piano Stack 1
    3|5 Prepared Grand 4
    4|5 Tine Hybrid|4173960 R&B E. Piano
    5|54173960 Hybrid EP
    6|5 Harpsichord 2|417 Harpsichord 8+4’
    7|5 VintageClavi2DNC|4 ClassicClav2 DNC
    12|5 Synth Marimba 3|417 Marimba Syn Seq
    16|5 Jazz Organ 1|4173960 Jazz Organ
    17|54173960 Rotary Organ
    18|541739 Perc.Short Deca|60 Perc.Short Decay
    19|54173960 Pipe Tutti 2
    21|5 Master Acc 1|4173960 Fisa Master
    22|541739 Melodica DNC
    23|5 Acc 2 16’+8’+4’|417 Acc.16,8,4’ Plus|3960 Acc.16,8,4' Plus
    24|54173960 Nylon Gtr Pro1
    25|54173960 Finger Tips
    26|5 Jazz Guitar DNC|417 Jazz Gtr 1 DNC|39 Jazz Gtr 2 DNC
    27|54173960 Guitarish
    28|54173960 Clean Funk
    30|54173960 Stereo Dist.Gtr
    32|5 Acoustic Bass 5|417 Acoustic Bass 2|3960 Acoustic Bass
    33|5 ChorusFinger Bass|4173960 Chorus Fing.Bass
    34|5417 Picked E. Bass 5|3960 Pick Bass 2
    35|54 MM Fretless DNC|1739 MM Fretless B.RX
    36|5 JBass Slap|417 JB Slap Bass
    38|5 SynBass Resonance|417 Syn Bass Reso.|3 Syn Bass Reso|960 Syn Bass Res
    39|5 SynBass Attack|4173960 Poinker Bass
    40|5439 Violin Expr. 1|17 Violin Expr. 3
    48|54173960 Octave Strings
    49|5417396 Movie Str.2 DNC|0 Movie Str.2 RX
    52|54173960 Wuuh Choir
    53|5 Soprano Vox 3|4 QueenNight Sopr.
    54|5 Synth Vox Lead
    55|54173960 Netherland Hit
    56|54173960 Warm Flugel
    57|54173960 Trombone Vel. 1
    58|5 Sousaphone
    59|5 Mute Cornet DN1|4 Muted Cornet DN1
    60|5 Soft Horns|417 Soft Horns 1|39 Soft Horns 3
    61|54173960 Attack Brass
    65|54173960 Alto Sax Pro
    66|54173960 Tenor Sax Expr.2
    71|54173960 Clarinet Pro 1
    73|54173960 Bambu Flute
    80|54173960 Old & Analog
    81|54173960 Phat Saw Lead
    84|5417 Lab Synth DNC
    85|5 Ultra Voice EDM
    87|54173960 Big & Raw
    88|5 Mellow Perc Pad|4 Mellow Perc. Pad
    89|54173960 Analog Pad 1
    90|5 Noisy Stab|4173960 Noisy Stabb
    91|54173960 Ravelian Pad
    92|5 Daylife Pad
    95|54173960 You Decide
    96|541739 Cycle Seq. 1
    97|541739 Tension Scene
    98|5 Rom Pluck
    99|5417 Eastern Depths
    102|5 Echo Noise Pad
    104|5 Sitar 1|4173960 Sitar
    107|5 Baglama 2|4173960 Ac. Baglama 2
    114|5 Bang Metal
    122|5 Weather Set
    125|54173960 Starship
    126|5 Life Set
    127|5 Cinematic Impact4
    @121.9
    0|5 Grand & Pad|4173960 Grand&MovingPad
    1|5 Japanese Jazz
    2|5 Grand & Layer 1|4173960 G.Piano Stack 2
    3|5 Japan Honky-Tonk
    4|5 Tine EP Thin|4173960 Thin E. Piano
    5|5 Tine EP Classic 2|4173960 Classic Tines
    6|5 Grand Harpsichord
    7|5 Clavi AC Detuned
    12|5 Synth Marimba 2
    16|5417 Gospel Organ 2|3960 Gospel Organ
    17|5 Percussion Org 1|417 Perc. Organ 1|3960 Perc. Organ 2V.
    18|5 BX3 Jazz 2|417 BX3 Jazz Pc.|3960 BX3 Jazz Pc. V.
    19|54173960 Pipe Tutti 3
    21|54173960 Cassotto
    22|541739 Harmonica 2 DNC
    23|5 Acc & Acc Bass|4173960 Acc. & Acc. Bass
    24|54173960 Brazilian Guitar
    25|54173960 Steel Folk Gtr
    26|5 Jazz Guitar Octav|417 Oct. Jazz Guitar
    27|54173960 L&R E.Guitar 1
    28|54173960 Disto Mute
    30|54173960 Dist. Guitar RX1
    32|5 Acoustic Bass 4|417 Ac. Jazz Bass|3960 Jazz Bass
    33|54173960 Bright Finger B.
    34|54173960 Ticktacing Bass
    35|5 Woofer Pusher|41739 Woofer Pusher 1
    36|5 SRBass Slap|4 SR Slap Bass
    38|53960 Digi Bass 1|4 Digi Bass 3|17 Digi Bass 2
    39|54173960 Synth Bass 80ish
    40|541739 Violin DNC
    48|54173960 Strings Quartet
    49|541739 Real Strings 1
    52|5 Ooh - Ah Voices|4173960 Oh-Ah Voices
    53|54 Lyrical Choir
    56|54173960 BeBop Cornet
    57|54173960 Trombone Vel. 2
    59|5 Mute Trumpet3 DN2|41 Cup Muted DN2
    60|5 French Horn 2|4 French Horn
    61|54173960 Trumpet Ens.
    65|54173960 Alto Sax Expr.
    66|5417 Jazz Tenor Sax 1|3 Jazz Tenor 1|960 Jazz Tenor RX
    71|54173960 Clarinet Pro 2
    73|54173960 Flute
    80|54173960 Gliding Square
    81|54173960 Glide Lead
    84|5417 Parallel Trance
    87|54173960 Cat Lead
    88|5 Waterland Pad|4 Waterland
    89|54173960 Analog Pad 2
    90|54173960 Mega Synth
    91|5 Synth Voices Pad2|4173960 Full Vox Pad
    92|5 SynthFretless&Pad
    95|54179 Double Sweep
    96|541739 Cycle Seq. 2
    97|5 Jungle Pad
    98|5 Strum Pluck
    99|5417 Rhythmical Synth
    102|5 Formant Bounce
    104|541739 Zither
    107|5 Baglama 3|4173960 Ac. Baglama Grp.
    114|5 Steel Drum Y-
    122|5 Noise Impact 1
    125|54173960 Burst Noise
    126|5 Horror Set
    127|5 Cinematic Impact5
    @121.10
    0|5 German Warm Grand|4 Warm Grand|1 Warm Piano|73960 Grand Piano RX
    1|5 Japan Grand Solo
    2|54173960 E. Grand Phaser
    3|5 Saloon Piano 1
    4|54173960 Dyno Tine EP 1
    5|54173960 Phantom Tine
    6|5 Hybrid Grand
    7|5 Clavi AD Detuned
    12|5 Synth Marimba 1
    16|54173960 BX3 Rock 1 V.
    17|5417 Perc. Organ 3|3960 Perc. Organ 1
    18|54173960 Jimmy Organ V.
    19|54173960 Pipe Tutti 4
    21|54173960 Arabic Accordion
    22|541739 Harmonica 3 DNC
    23|5 Tango Accordion 1|4173960 Tango Accordion
    24|54173960 Nylon Vel. Harm.
    25|54173960 Mandolin Key Off
    26|5 Synth Guitar|4 Pat Guitar Synth
    27|54173960 L&R E.Guitar 2
    28|54173960 Clean Funk RX1
    30|54173960 Dist. Guitar RX2
    32|5417 Organ Bass|3960 Organ Pedal 1
    33|5417 FingerE.Bass1 RX|3960 Finger Bass 3
    34|5417 Picked E.Bass RX|3960 Picked Bass RX
    35|5 FretlessBass2 DN1|4 FretlessVib.DN1
    38|543960 Digi Bass 2|17 Digi Bass 3
    39|54173960 Autofilter Bass
    40|5 Violin 8 DN2|4 Violin DN2
    48|54173960 Symphonic Bows
    49|541739 Real Strings 2
    52|54173960 Slow Choir
    53|5 Movie Choir|4 Unknown Choir
    56|54173960 Trumpet Pro 1
    57|54173960 Trombone Vel. 3
    59|5 Mute Trumpet2 DN2|41 Real Muted DN2
    60|54 French Horns
    61|54 Trombones DNC|173960 Trombone Ens.
    65|5 Classic Alto Sax|417 Alto Sax|396 Alto Sax RX|0 Alto Sax RX2
    66|5417 Jazz Tenor Sax 2|3 Jazz Tenor 2|960 Jazz Tenor
    71|54173960 Reeds & Saxes
    73|5417 Jazz Flute|3960 Jazz Flute RX
    80|54173960 Sine Switch
    81|54173960 Fire Wave
    84|5 Deep Mod DNC|417 Deep Modul. DNC
    87|54173960 OB Lead
    88|54 Meditation Stack
    89|54173960 Analog Pad 3
    90|54173960 Tecno Phonic
    91|54173960 Dance ReMix
    92|5 Synth Bells Pad
    95|5 Swam Noise Pad
    96|5417 S&H Pad DNC
    97|5 Atmos Lead
    98|5 Triangle Pluck
    99|5417 Wide Attack
    102|5 Side Chain Loft
    122|5 Noise Impact 2
    125|5 Video-Game Set
    126|5 Quiz Show Set
    127|5 Cinematic Impact6
    @121.11
    0|5 German Grand Solo|41 Grand Piano Demo|73960 Grand RX DEMO
    1|5 Japan Grand Dry
    2|541739 Road Piano
    3|5 Honky-Tonk Piano2
    4|5 Tine EP Club|4173960 Club E. Piano
    5|54173960 DW8000 EP
    7|5 Clavi BC Detuned
    16|54173960 VOX Legend
    17|5 Percussion Org 2|417 Perc. Organ 2|3960 Perc. Organ 3V.
    18|54173960 Rock Organ 2
    19|54 Tutti A
    21|54173960 Sweet Musette
    22|5417 Harmonica 1 DN1
    23|5417 Bandoneon DNC
    24|54173960 Nylon Gtr Pro2
    25|54173960 Mandolin Trem.
    27|54173960 Country Nu
    28|54179 Clean Funk RX3|360 Clean Funk RX2
    30|5417 Dist. Guitar|3960 Dist. Clean Gtr
    32|5417 Organ Pedal|3960 Organ Pedal 2
    33|5417 More Mid Bass|3 More mid! Bass|960 More Mid! Bass
    34|5417 Picked E. Bass 3|3960 Picked E.Bass 3
    35|5 FretlessBass1 DN1|41 Fretless Bs DN1
    38|5 SynBass PickDark2|417 Digi Bass 1|3960 Digi Bass 3
    39|54173960 Monofilter Bass
    40|5 Violin 9 DN2|4 Violin Expr. DN2
    48|54173960 Ensemble & Solo
    49|5417 ConcertStrings 1|39 Concert Strings
    52|54173960 Grand Choir
    53|5 Movie Ensemble|4 Unknown Ens.
    56|54173960 Trumpet Pro 2
    57|54173960 Trombone Pro Vel
    59|5 Mute Trumpet1 DN1
    60|5 French Horn 1|4 Real French Horn
    61|54173960 Trombones
    65|5 Sax Ensemble 1|4173960 Cool Sax Ens.
    66|54173960 Reed of Power
    71|54173960 Klarnet 1
    73|5417396 Flute DNC|0 Flute RX
    80|54173960 Square Rez
    81|54173960 Rezbo
    84|5417 Justified
    87|54173960 A Leadload
    88|5 Bright Hoover Pad
    89|54173960 Vintage Pad
    90|54173960 Farluce
    91|5 Fresh Air 2 Pad|4173960 Fresh Air 2
    92|5 Solaris Pad
    96|541 Rhythmsphere
    97|5 Atom Seq 1
    98|5 Triangle Noise
    99|5 Layers Enjoy Pad|41 Layers Enjoy
    102|5 Stories Pad
    122|5 Digi Boiling 1
    125|5 Cartoon Set
    126|5 Talk Show Set
    127|5 Cinematic Impact7
    @121.12
    0|5 German Pop Grand|417 Pop Grand|39 Grand Piano Live
    1|5 Japanese Grand RX
    2|5 Electric Grand 3|4 E. Grand Piano
    4|5 Wurly Classic 2|4173960 Classic Wurly 2
    5|54173960 Sweeping EP
    7|5 Clavi BD Detuned
    16|54173960 Arabian Organ
    17|5 Jazz Organ 2|417 Wunder Organ|39 Classic Perc.Org
    18|54173960 BX3 Rock 4 V.
    19|54 Tutti B
    21|5417 Cassotto 16’|3960 Cassotto 16'
    22|5417 Harmonica 1 DN2
    23|5417 Bandoneon Sync
    24|54173960 Nylon Gtr RX1
    25|54173960 Reso Guitar
    27|54173960 Funky Wah RX
    28|54173960 Funk Stein RX1
    30|54173960 Dist. Steel Gtr
    32|5 Real Ac. Bass|417 Real Ac. Bass 2|39 Real Ac.Bass RX
    33|54173960 Finger Slap
    34|5 Vintage PickBass1|41739 Vintage P. Pick
    35|5 SynBass Soft
    38|54173960 Blind As A Bat
    39|54173960 Reso Bass
    40|5 Violin 7 DN1|4 Conc. Violin DN1
    48|54173960 Chamber Strings
    49|54179 StrappatoStrings
    52|54173960 Choir Light
    53|5 Soprano Vox Pad|4 Sweet Sopr. Halo
    56|5 Flugelhorn 2|4173960 Sweet FlugelHorn
    57|5 Trombone 1|4173960 Trombone
    59|5 Wah Trumpet 1 DN1
    61|54173960 Tight Brass 4
    65|5 Alto Sax 8 DNC|4179 Alto Sax 1 DNC|36 Alto Sax DNC|0 Alto Sax RX1
    66|5 Tenor Sax 8 DNC|4179 Tenor Sax 1 DNC|36 Tenor Sax DNC|0 Tenor Sax RX
    71|54173960 Klarnet 2
    73|541739 Orch. Flute DNC
    80|54173960 Port Whine
    81|54173960 Synth Pianoid
    84|5417 Revolution
    87|54173960 Bass Phat Saw
    89|54173960 OB Pad
    90|54173960 Big Sweep Stab
    91|54173960 Pop Synth Pad 2
    96|5 Running Pad|4 Running
    97|5 Atom Seq 2
    98|5 Triangle Electro
    99|5 Hypnotic Stack|4 Ipnotic Stack
    122|5 Digi Boiling 2
    125|5 Invader Set
    126|5 Flying Saucer
    127|5 Cinematic Bang 1
    @121.13
    0|5 German Grand|417 Concert Grand|39 Concert Grand RX
    1|5 Japanese Upright
    2|5 Grand & Layer 2|4 It.Grand & Stack
    4|54173960 Soft Wurly
    5|54173960 White Pad EP
    7|5 Clavinet AC
    16|54173960 Gospel Organ V.
    17|5 SynBass Techno 2|417 Org. Synth Pulse
    18|5417960 Jimmy Organ|3 Jimmy Organ DNC
    19|54 Sesquialtera
    21|54173960 Cassotto Or.Tune
    22|5417 Harmonica 2 DN1
    23|5417 Bandoneon Short
    24|54173960 Nylon Gtr RX2
    25|54173960 Steel Slide Pro1
    27|54173960 Clean Gtr Pro 1
    28|54173960 Funk Stein RX2
    30|541 Dist. Gtr 3 DNC|7 Dist. Gtr 2 DNC|39 Dist. Gtr 1 DNC
    32|5 Acoustic Bass 1|417 Real Ac. Bass 1|39 Real Ac.Bass
    33|5417 FingerE.Bass2 RX|396 Finger Bass RX|0 Finger Bass RX2
    34|5 Jazz Pick Bass|41739 Picked Jazz Bass
    38|5 SynBass Jungle 1|4173960 Jungle Bass
    39|54173960 Auto Pilot 2
    40|5 Violin 6 DN2|4 ClassicViolinDN2
    48|54173960 Arabic Strings
    49|5 StringEnsembleDNC|4 Real Strings DNC
    52|54173960 Strings Choir
    53|54 Hmm Choir
    56|54173960 Flugel Horn Pro
    57|5417396 Trombone DNC|0 Trombone RX
    61|54173960 Fat Brass
    65|541739 Jazz Sax 1 DNC
    66|541739 Tenor Sax 2 DNC
    71|5 Clarinet 3 DNC|4179 Clarinet 1 DNC|36 Clarinet DNC|0 Clarinet RX
    73|54179 Jazz Flute 1 DNC|3 Jazz Flute DNC
    80|54173960 2VCO Planet Lead
    81|5417 Summit Pulse
    84|5417 Side Distortion
    87|54179 Next Dance DNC
    89|54173960 Dark Anna
    90|5417390 Korgmatose|6 KORGmatose
    91|5 Choir Sequence|41739 Choir-Sequence
    96|5 Hans Pad|4 Hans Sound
    97|5 Atom Seq 3
    98|5 Plug Perk Hall
    99|5 Pat Fretless
    122|5 Cave Window
    125|5 Motor World
    126|5 Darka
    127|5 Cinematic Bang 2
    @121.14
    0|541 Pop Upright
    1|5 Japan Upr Bright
    2|5 Electric Grand 1
    4|54173960 Hard Wurly
    5|5 FM Tine 4|4173960 Digi E. Piano
    7|5 Clavinet AD
    16|54173960 Drawbars Organ
    17|5 Pluck Organ
    18|5417 BX3 Rock 1
    19|54 Plenum A
    21|54173960 Cassotto NorTune
    22|5417 Harmonica 3 DN1
    24|54173960 Nylon Slide Pro
    25|54173960 Steel Slide Pro2
    27|5 Single Coil Gtr|4173960 Single Coil Pro
    28|54173960 Clean Guitar RX1
    30|5 Distorted Gtr2DNC|4139 Dist. Gtr 2 DNC|7 Dist. Gtr 1 DNC
    32|5 Acoustic Bass 2|417 Acoustic Bass 1
    33|5173960 FingerB.& Guitar|4 FingerB.&Guitar
    34|5 FSBass Pick DN1|4 FS Pick BsDN1
    38|54173960 Auto Pilot 1
    39|5 SynBass Deep|417 Phunk Synth Bass|3960 Bass4 Da Phunk
    40|5 Violin 5 DN1|4 ClassicViolinDN1
    48|5417 OrchestraTutti 1|3960 Orchestra Tutti1
    49|5 Spiccato Strings|4 Real Spiccato
    52|5 Scat Voices 2|4173960 Femal&Male Scat
    53|5 Pad Choir
    56|54173960 Trumpet
    57|541739 Jazz Trb. 2 DNC
    61|54173960 Dyna Brass 1
    65|541739 Jazz Sax 2 DNC
    66|5 Tenor Sax 7 DNC|41739 Tenor Sax 3 DNC
    71|541739 RealClarinet DNC
    73|541739 Jazz Flute 2 DNC
    80|5417 Simple Square
    81|5417 Reverse Pulse
    84|54 Dubstep Synth
    87|54179 Bros Buzz Y+
    89|54173960 Symphonic Ens.
    90|54 Matrix 12 Pad
    91|5 Far Memories Pad|4173 Far Memories|9 Far memories
    97|5 Atom Seq 4
    125|5 Lava Gruncy
    127|5 Cinematic Bang 3
    @121.15
    0|541 Upright Piano
    1|5 Japan Upr Dark 1
    2|5 Electric Grand 2
    4|54173960 Velo Wurly
    5|54173960 FM Pad EP
    7|5 Clavinet BC
    16|5 Lower Organ 2|417 Organ Low 2|3960 Organ Low 2 V.
    18|5417 BX3 Rock 2
    19|54 Plenum B
    21|54173960 Detune Accordion
    22|5417 Melodica
    24|54173960 Nylon Guitar
    25|54173960 Steel Guitar RX1
    27|54173960 Clean Gtr Pro 2
    28|54173960 Clean Guitar RX2
    30|5 Power Chords|417 Power Chords 1|39 Power Chords RX
    33|5417 Finger E.Bass 6|3960 Finger Bass 4
    34|5 FSBass Pick DN2|4 FS Pick BsDN2
    38|54173960 Hybrid Bass
    39|54173960 Synth Bass 2
    40|5 Violin 1 DN2
    48|54173960 Strings & Horns
    49|5 Staccato Strings|4 Real Staccato
    52|54173960 Femal Scat
    56|54173960 Trumpet Expr.1
    57|541739 Jazz Trb. 1 DNC
    61|5 Expressive Brass|4173960 Brass Expr.
    65|5417 Real Sax Ens.|39 Real Sax Ens. RX
    66|5 Tenor Sax 6 DNC|41739 Tenor Sax 4 DNC
    71|541739 JazzClarinet DNC
    73|5 Concert Flute DN1|41 ConcertFlute DN1
    80|54 Sub Harmonic
    81|54 Polysix
    84|54 Caos Synth
    87|5417 Fat Synth|9 Next Morph Y+
    89|54173960 Warm Pad
    90|5417 Square Pad
    91|541739 Atmoschoir Pad
    97|5 Atom Seq 5
    125|5 Brain Core
    127|5 Cinematic Bang 4
    @121.16
    0|5 Italian Grand|4 Italian Piano
    1|5 Japanese Upr Det
    2|5 M1 Piano 1
    4|5 Wurly Tremolo 2|417 Tremolo Wurly 2|3960 Tremolo Wurly
    5|54173960 FM Stack EP
    7|5 Clavinet BD
    16|54173960 Organ Mid V.
    18|5417 BX3 Rock 3
    19|54 Plenum C
    21|54173960 2 Voices Musette
    24|54173960 RealNylon Gtr ST
    25|54173960 Steel Guitar RX2
    27|54173960 Stra. Vel. Pro
    28|54173960 Clean Guitar RX3
    30|5 Distorted Gtr1DNC|41 Dist. Gtr 1 DNC
    33|5417 Finger Bass DN1|396 Finger Bass DNC|0 Finger Bass RX1
    34|5 SRBass Pick DN1|4 SR Pick Bs DN1
    38|54173960 Dr. Octave
    39|5 SynBass Wah 4|417 Disclosure Bass
    40|5 Violin 2 DN1
    48|5 Orchestra & Oboe1|4173960 Orch. & Oboe 1
    49|5 Marcato Strings|4 Real Marcato
    52|54173960 Male Scat
    56|54173960 Trumpet Pro 3
    57|541739 Soft Trb. DNC
    61|54173960 Brass & Sax
    65|541739 Jazz Sax 3 DNC
    66|5 Tenor Sax 2 DN1|417 Tenor Sax DN1
    71|541739 SoloClarinet DNC
    73|5 Concert Flute DN2|41 ConcertFlute DN2
    80|5 Fing Glide Square|41 Fing.GlideSquare
    81|54 Polysix & Sub
    84|5 Folk EDM
    87|5417 Trance Filter
    89|54179 Next Analog
    90|54 Synth Whooo
    91|5 Mixed Echoes Pad|417 Mixed Echoes
    97|5 Atom Seq 6
    125|5 Siren Set
    127|5 Cinematic Bang 5
    @121.17
    0|5 Italian Grand Dry|4 It. Piano
    1|5 Japan Upr Dark 2
    2|5 Grand & FM 1
    4|5 Wurly Classic 1|4173960 Classic Wurly 1
    5|5 FM Tine 3|4 VPM Tine 3|17 VPM Tine|39 VPM E. Piano
    16|54173960 Organ Hi V.
    18|5417 BX3 Rock 4
    19|54 Plenum D
    21|54173960 3 Voices Musette
    24|54173960 Real Nylon Gtr
    25|54173960 12 Strings Pro
    27|54173960 Stra. Gtr Slide
    28|54173960 Clean Guitar RX4
    30|541 33X B Dst DNC
    33|541739 Vintage P.Round
    34|5 SRBass Pick DN2|4 SR Pick Bs DN2
    38|5 SynBass Wah 5|4173960 Drive Bass
    39|5 SynBass Perc 2|417 Fancy Bass
    40|5 Violin 3
    48|5 Orchestra & Oboe2|4173960 Orch. & Oboe 2
    49|5 Ballad StringsDNC|4 Ballad Strs. DNC
    52|5 Scat Voices&Bass2|417 Scat V.& Bass 1|3960 Scat V.& Bass1
    56|54173960 Alp Trumpet
    57|541739 Trb. Expr. DNC
    61|54173960 Film Brass
    65|5 Alto Sax 7 DNC|41739 Alto Sax 2 DNC
    66|5 Tenor Sax 3 DN2|4 Tenor Sax 1 DN2|17 Tenor Sax DN2
    71|5417 Clar & Sax Ens 1|39 Clar & Sax Ens.1
    73|541 Latin Flute DN1
    80|541 Square Solo
    81|5 Mono Saw Detune|417 MonoSaw Detune
    87|5417 Vintage Monster
    89|5 Warm Buzz Pad|4179 Warm Buzz
    90|5 Analog Synth 1|4 Analog Synth
    97|5 Atmos Melody 1
    125|5 SFX Catalog 1
    127|5 Cinematic Bang 6
    @121.18
    0|5 Italian JazzGrand|4 Italian Jazz P.
    1|5 Japan Upr Dry
    2|5 MK I Stage 2
    4|5 Tine EP|417 Tine E. Piano 1|3960 Tine E.Piano RX
    5|5 FM Tine 1|4 VPM Tine 1
    16|54173960 Drawbars Fast V.
    19|54 Plenum E
    21|54173960 French Musette
    24|5 Classic Gtr 3 DNC|417 Nylon GuitarDNC|396 Nylon Guitar DNC|0 Nylon Guitar RX
    25|54173960 12 Strings RX
    27|5 Chorus Guitar 2|4173960 Chorus Gtr Pro
    28|54173960 Clean Guitar RX5
    30|541 33X B Dst Mute
    33|5 Vintage PickBass3|41739 Vintage P. Flat
    34|5 JBass Pick DN1|417 JB Pick Bs DN1
    38|5 SynBass Wah 2|4173960 Synth Bass 1
    39|5 SynBass Saw|417 Basic Saw Bass
    40|5 Violin 4
    48|5 Strings&Glockensp|4173960 Strings & Glock.
    49|54 Ballad Strings
    52|5417 Scat V.& Bass 2|3960 Scat V.& Bass2
    56|5417 TrumpetShake Y+|3960 Trumpet Shake Y+
    57|54179 Jazz Trb. 3 DNC|3 Jazz Trb.3 DNC
    61|54173960 Brass Slow
    65|541739 SoftLatinSax DNC
    66|5417 Tenor Growl DN1
    71|5417 Clar & Sax Ens 2|39 Clar & Sax Ens.2
    73|541 Latin Flute DN2
    80|541 Square & Pulse
    81|5 Mono Saw 2 Octave|417 MonoSaw 2 Oct.
    87|5 Monster Synth|417 Monster & Dist.
    89|5417 Big Side Attack
    90|5 Analog Synth 2|4 Synth Yes
    97|5 Atmos Melody 2
    125|5 SFX Catalog 2
    127|5 Cinematic Bang 7
    @121.19
    0|5 Cinematic Grand
    1|5 Japan Upright RX
    4|5417 Tine E. Piano 2|3960 Tine E. Piano
    5|5 FM Tine 2|4 VPM Tine 2
    16|54173960 Drawbars Slow V.
    19|54 Pipe Cornet
    21|5 Acc Clarinet|4173960 Acc.Clarinet OT
    24|5417960 Natural Nylon|3 Natural NylonDNC
    25|5 Steel Guitar6 DNC|417 SteelGtrPro DNC|3960 Steel Guitar Pro
    27|54173960 Vintage S. 1
    28|54173960 Muted Guitar
    33|5417 5StringsBass RX|39 5 Strings BassRX
    34|5 JBass Pick DN2|417 JB Pick Bs DN2
    38|5 SynBass Perc 1|417 Willy FM Bass
    39|5 Pulse Bass|417 SimplePulse Bass
    48|5417 OrchestraTutti 2|3960 Orchestra Tutti2
    49|54 Studio Strings
    52|5417 Scat Voices|396 Scat Voices RX|0 Scat Voices RX2
    56|54173960 Concert Trumpet
    57|5417 HardTrombone DNC
    61|54173960 Fanfare
    65|5417 Sax Ens. Legato
    66|5 Tenor Sax 4 DN1|4 Tenor Sax 2 DN1
    71|5 Clarinet 4 DNC|41739 Clarinet 2 DNC
    80|5 Wobbly Razor
    81|5 Mono Saw 3 Octave|417 MonoSaw 3 Oct.
    87|5 Fat Synth Oct Sub|4 FatSynth OctSub
    89|5 80’s Mellow Pad|4 80's Mellow
    90|54 Poly6 + JP8
    97|5 Atmos Melody 3
    125|5 SFX Catalog 3
    127|5 Cinematic Bang 8
    @121.20
    0|5 Austrian Grand
    4|5 Tine Suitcase 1|4173960 Suit E.Piano 1
    5|5 FM Piano 1 RM
    16|5 BX3 Jazz 1|417 BX3 Jazz|3960 BX3 Jazz V.
    19|5 Viola + Cornet|4 Viola+Cornet
    21|54173960 Acc. Clarinet NT
    24|5 Classic Gtr 2 DNC|41739 Concert Gtr DNC
    25|54173960 Steel Guitar 2
    27|54173960 Clean Guitar 1
    28|54173960 Clean Guitar RX6
    33|541739 Dark E.Bass 1
    34|5 HBass Pick&Fing1
    38|5 SynBass Legato|4 LegatoSynthBass
    39|5 SynBass Fifth|4 Fifth Bass
    48|5 Orchestra & Flute|4173960 Orchestra&Flute
    49|54 Soft Strings
    52|5417396 Scat Voices DNC|0 Scat Voices RX1
    56|54173960 Concert Trp. Pro
    57|5 Jazz Trombone DN1|417 Jazz Trb. DN1
    61|54173960 Movie Brass
    65|5417 Jazz Sax DN1
    66|5 Tenor Sax 5 DN2|4 Tenor Sax 2 DN2
    71|5 Clarinet 5 DNC|41739 Clarinet 3 DNC
    80|5 Syn Clarinet Lead
    81|5417 Fast Glide Saw
    87|5417 Noised Lead DNC
    89|5 80’s Super Pad|4 80's Super Pad
    90|5 Big & Brite Pad
    97|5 Atmos Melody 4
    125|5 SFX Catalog 4
    @121.21
    0|5 Austrian Classic
    4|5 Tine Suitcase 2|4173960 Suit E.Piano 2
    5|5 FM Piano 2 RM
    16|54173960 BX3 Gospel V.
    19|5 Principal 8’|4 Principal 8'
    21|5 Acc Piccolo|4173960 Acc. Piccolo OT
    24|541739 Concert Gtr Pro
    25|54173960 Pop Steel Gtr 1
    27|54173960 Solid Guitar
    28|54173960 5th Mute Gtr
    33|5417 FingerE.Bass3 RX|39 Finger Jazz B.RX
    34|5 HBass Pick&Fing2
    38|5 SynBass Drone 3|41 Wide Bass
    39|5 SynBass PickDark1|41 Robert Bass
    48|54173960 Strings Ens. 1
    52|5 Scat Voices 3|41739 Cycle Scat 1
    56|54173960 Cornet Expr.
    57|5 Jazz Trombone DN2|417 Jazz Trb. DN2
    61|54173960 Power Brass
    65|5417 Jazz Sax DN2
    66|54 Soft Tenor DN1
    71|5 Clarinet 2 DN1|417 RealClarinet DN1
    80|5 Square Pulse
    81|5 Thin Pul Seq DNC|417 Thin PulSeq DNC
    87|5 Disco Synth Bass
    89|5 Symphonic Pad
    90|5 SolOr Pad Y-
    97|5 Atmos Melody 5
    125|5 SFX Catalog 5
    @121.22
    0|5 Austrian Jazz
    4|54173960 Dyno Tine EP 2
    5|5 FM Piano 3
    16|5 Theatre Organ 2|4173960 Theatre Organ 1
    19|5 Pipe Flute 8’|4 Pipe Flute 8'
    21|54173960 Acc. Piccolo NT
    24|5417 Concert 12 Str|39 Concert 12Str RX
    25|54173960 Pop Steel Gtr 2
    27|5417 Clean Jazz 2|3960 Clean Jazz 1
    28|5417 Strat N Cln Mute
    33|541739 Dark E.Bass DNC
    38|5 SynBass Wah 1
    39|5 Trap Bass
    48|5417 Strings Ens. 3|3960 Strings Ens. RX
    52|541739 Cycle Scat 2
    56|54173960 Cornet Pro 1
    57|5 Soft Trombone DN1|417 Soft Trb. DN1
    61|54173960 Dyna Brass 2
    65|5 Alto Sax 4 DN1|417 PopAltoSax DN1
    66|54 Soft Tenor DN2
    71|5 Jazz Clarinet DN1|417 JazzClarinet DN1
    80|5 Distort Square
    81|541 Spire Synth
    87|5 Vintage MG
    89|5 OB Pad
    90|5 Fast Phat Slow Y-
    97|5 Atmos Melody 6
    125|5 SFX Cinematic
    @121.23
    0|5 Austr Grand Dry
    4|54173960 Bell E. Piano 1
    5|5 FM Piano 4
    16|5 Theatre Organ 5|4173960 Theatre Organ 2
    19|5 Gamba 8’|4 Gamba 8'
    21|5 Master Acc 2|4173960 Master Accordion
    24|5 Cavaquinho 2|41739 Cavaquinho 1
    25|54173960 Pop Steel Slide
    27|5 Jazz Guitar Clean|417 Clean Jazz 1|3960 Clean Jazz 2
    28|54 Strat N DI Mute
    33|5 Vintage PickBass2|41739 Vintage P. Bass
    38|5 Quadra Bass 1 Y-
    39|5 SynBass & Kick 1
    48|5417 ConcertStrings 2|3960 Concert Str.RX
    52|5 Treble Voices|41739 Little Boy Voice
    56|54173960 Cornet Pro 2
    57|5 Soft Trombone DN2|417 Soft Trb. DN2
    61|54173960 Sforzato Brass
    65|5 Alto Sax 5 DN1|417 Alto Sax DN1
    66|5 Tenor Sax 1 DN2
    71|5 Xaphoon
    80|5 Square Tube 1
    81|54 Leadspace
    87|5 Formant Fade
    89|5 Air Pad 1
    90|5 Octave Pad
    97|5 Atmos Melody 7
    125|5 SFX Industry
    @121.24
    0|5 Austr Solo Grand
    4|54173960 Bell E. Piano 2
    5|5 FM Piano 5
    16|54173960 Theatre Organ 3
    19|54 Trumpet Pipes
    21|5 Accordion 1|4173960 Accordion
    24|5 Cavaquinho 3|41739 Cavaquinho 2
    25|54173960 Pop SteelGtr RX1
    27|5417 ‘54 E. Guitar|3960 '54 E. Guitar
    28|541 Tele M Cln Mute
    33|541739 Dark E.Bass 2
    38|5 Quadra Bass 1 AT
    39|5 SynBass & Kick 2
    48|5 Full Orchestra|417 Strings&Orch.V.|39 Archi & Orch. V.
    52|54 Firemen Choir
    56|54179 JazzTrumpet1 DNC|36 Jazz Trumpet DNC|0 Jazz Trumpet RX
    57|5417 HardTrombone DN1
    61|54173960 Double Brass
    65|5 Alto Sax 6 DN1|417 SoftAltoSax DN1
    71|5 Clarinet 1 DN2
    80|5 Square Tube 2
    81|54 EDM Synth
    87|5 SynBass Drone 2
    89|5 Air Pad 2
    97|5 Atmos Melody 8
    125|5 SFX Life
    @121.25
    0|5 Austrian Grand RX
    4|5 Tine EP Damper|417 EP+Damper 1|396 EP+Damper 1 DNC|0 EP+Damper 1 RX
    5|5 FM Piano 6
    16|54173960 Theatre Organ 4
    19|54 Pipe Octave
    21|5 Steirische Acc 1|4173960 Steirisch.Akk.1
    24|5 Ukulele 1|4179 Real Ukulele|3 Ukulele
    25|54173960 Pop SteelGtr RX2
    27|54173960 Clean Guitar 2
    28|54 Tele M DI Mute
    33|5 PBass 2 Fing DN1|41 PBsFing.Vint.DN1
    38|5 Quadra Bass 1-/+Y
    39|5 SynBass Dark
    48|5 Movie Strings 2|4 Cinematic Ens.
    52|54 Full Choir
    56|54179 JazzCornet 1 DNC|36 Jazz Cornet DNC|0 Jazz Cornet RX
    57|5417 HardTrombone DN2
    61|54173960 Brass Hit
    65|5 Sax Ens. Leg+Sfz|4 SaxEns.Leg.Sfz
    71|5 Folk Clarinet DN2
    80|5 Mid Square Pulse
    81|54 Dance Basic
    87|5 SynBass Drone 1
    97|5 Atmos Melody 9
    125|5 SFX Melody&Athmos
    @121.26
    4|5 EP+Damper|417 EP+Damper 2|396 EP+Damper 2 DNC|0 EP+Damper 2 RX
    5|5 FM Piano 7
    16|54173960 Tibia
    19|54 Pipe Super Oct.
    21|5 Steirische Acc 2|4173960 Steirisch.Akk.2
    24|5417960 Ukulele Gtr
    25|54173960 Mandolin Ens. 1
    27|54173960 Tel. Midddle
    28|54 LesP M Cln Mute
    33|5 PBass 2 Fing DN2|4 PBsFing.Vint.DN2
    38|5 SynBass Pick
    48|5 String Quartet 2|41 Real Quartet 1
    52|5 Scat Voices&Bass1|4 DaDiPaTu & Bass
    56|541739 Trumpet Expr.DNC
    57|5 Trombone 1 DN1
    61|54173960 Brass Fall
    65|5 Alto Sax 1 DN2
    71|5 Klezmer Clar1 DN2
    80|5 Square Tooth
    81|541 Triangle Solo
    87|5 Mini Classic 1
    97|5 Atmos Melody 10
    125|5 SFX TV & Show
    @121.27
    4|541739 Tine EP Phaser
    5|5 FM Piano 8
    16|5417 Tibia 16+8+4’|3 Tibia 16+8+4|960 Tibia 16+8+4'
    19|54 Pipe Fifth
    21|5 Steirische Acc 3|4173960 Steirisch.Akk.3
    24|5 Cavaquinho 1|4179 Real Cavaquinho
    25|54173960 Mandolin Ens. 2
    27|54173960 Tel. Bridge
    28|54 LesP M DI Mute
    33|5 SRBass Fing DN1|4 SR Finger BsDN1
    38|5 SynBass Glide
    48|5 String Quartet 3|41 Real Quartet 2
    52|5 Scat Voices 1|4 DaDiDuLaPaTu
    56|541739 JazzTrumpet2 DNC
    57|5 Trombone 2 DN2
    61|54173960 Tight Brass 1
    65|5 Alto Sax 2 DN2
    71|5 Klezmer Clar2 DN1
    80|5 Double Square
    81|541 Saw Solo
    87|5 Mini Classic 2
    97|5 Atmos Melody 11
    @121.28
    4|541739 Tine EP Dyno
    5|5 FM Piano 9
    16|54173960 Tibia & Vox
    19|5 Principal + Flute|4 Principal+Flute
    21|5 Steirische Acc 4|4173960 Steirisch.Akk.4
    24|5 7 Str. Guitar DNC|4 7Str.GuitarDNC
    25|54173960 RealSteel Gtr ST
    27|54173960 Real El. Gtr ST1
    28|541 Strat B DI Mute
    33|5 SRBass Fing DN2|4 SR Finger BsDN2
    48|5 Movie Orchestra|4 Epic Soundtrack
    52|5 Choir&Scat Voices|4 Choir & Scat
    56|541739 JazzTrumpet3 DNC
    57|5 Trombone 3 DN2
    61|54173960 Tight Brass Pro
    65|5 Alto Sax 3 DN2
    80|5 MB Square RM
    81|541 16-8-4 & Sub32
    87|5 Mini Classic 3
    97|5 Atmos Melody 12
    @121.29
    4|539 Tine EP Amp/Phas|417 Tine EP Amp/Pha
    5|5 FM Piano 10
    16|54173960 Post Horn Trem.
    19|54 Nazard A
    21|541739 Classic Musette
    24|5 Classic Gtr 1 DNC
    25|5417 RealFolk GtrST 1|3960 RealFolk Gtr ST1
    27|54173960 Real El. Gtr ST2
    28|541 33X B DI Mute
    33|5 JBass Fing DN1|417 JB Finger BsDN1
    48|5 Movie Strings 1|4 Movie Action
    56|541739 JazzCornet 2 DNC
    61|54173960 Tight Brass 2
    65|5 Sax Quartet
    80|5 Lyle Solo
    81|5 Next Glide EDM
    87|5 Mini Classic 4
    97|5 Atmos Melody 13
    @121.30
    4|5 Tine EP Distorted|41739 Dist. Tine EP
    5|5 FM Piano 11
    16|5 Theatre Organ 1|4173960 Big Theatre Org.
    19|54 Nazard B
    21|5417 Cassotto 16’ DNC
    25|5417 RealFolk GtrST 2|3960 RealFolk Gtr ST2
    27|54173960 Real El. Guitar1
    28|5 Wah Guitar|41 Groove Gtr Wah
    33|5 JBass Fing DN2|417 JB Finger BsDN2
    48|54 Strings & Vocal
    56|5417 JazzTrumpet4 DNC
    61|54173960 Brass of Power
    80|5 Mini 3Rect
    81|5 Stack Attack
    87|5 Mini Classic 5
    97|5 Atmos Melody 14
    @121.31
    4|5 Tine EP Wet|41739 Wet Tine EP
    5|5 FM Piano Dark
    16|54173960 Tibia & Kinura
    19|5 Flute8’ + Flute4’|4 Flute8'+Flute4'
    21|5 Italian Acc 16’|4 It. Accordion16'
    25|54173960 Real Steel Gtr
    27|54173960 Real El. Guitar2
    28|5 Strat Mutes Y-
    33|5 SRBass Fing&Slap|4 SR Fing.Slap Bs
    48|5 String Quartet 1
    56|5417 Cornet Legato
    61|54173960 Brass Section
    81|5 ModuLead
    97|5 Atmos Melody 15
    @121.32
    4|5 Tine EP Bell|41739 Bell Tine EP
    5|5 FM Hybrid
    16|54173960 Tibia Vox Glock
    19|5 Flute8’ + Flute2’|4 Flute8'+Flute2'
    21|5 Italian Acc 8’|4 It. Accordion 8'
    25|54173960 Real Folk Gtr
    27|5 Stra. Gtr DNC|41739 Stra. Gtr 1 DNC
    28|5 Mute OD Guitar
    33|5 JBass Fing&Slap|417 JB Fing.Slap Bs
    56|5417 Jazz Cornet DN1
    61|54173960 Big Band Brass 1
    81|5 X-Mod Saw EDM
    97|5 Atmos Melody 16
    @121.33
    4|5417 Suit Case88 EP2|39 Suit Case88 EP1
    5|5 FM Piano Soft
    16|5417 Organ Low+1’V.|39 Organ Low+1'V.
    19|5 Gamba + Flute|4 Gamba+Flute
    21|5 Italian Acc 4’|4 It. Accordion 4'
    25|5 12 Str Guitar DNC|417 Strum 12Str. DNC|3960 Real 12 Strings
    27|5 Strat UpDown DNC|417 Stra.GtrUpDwDNC|39 Stra. Gtr 2 DNC
    28|5 Palm Open E Gtr
    33|5 PBass 1 Fing DN1|41 PBs Fing.Pop DN1
    56|5417 Jazz Trumpet DN1
    61|54173960 Big BandShake Y+
    81|5 Dark Stack EDM
    97|5 Atmos Melody 17
    @121.34
    4|5 TineEP88 Suitcase|417 Suit Case88 EP1|39 Suit Case88 EP2
    5|5 FM Piano&Pad
    16|541739 Organ HiMix1 V.
    19|54 Celeste
    21|5 ItalianAcc16’Bass|4 It.Acc. 16'+Bass
    25|5 Folk Guitar DNC|417396 RealFolk Gtr DNC|0 RealFolk Gtr RX
    27|541739 Chorus Gtr DNC
    33|5 PBass 1 Fing DN2|41 PBs Fing.Pop DN2
    56|5417 Jazz Trumpet DN2
    61|5 Trumpets & Tromb|417 Trpts & Trombs|3960 Trpts &Trombs
    81|5 Distonic Lead EDM
    97|5 Atmos Melody 18
    @121.35
    4|5417 E. Piano Noise|39 E.Piano RX Noise
    5|5 Synth Piano 1
    16|541739 Organ HiMix2 V.
    19|54 Terziana
    21|5 Cinematic Acc|4 Fisarmony
    25|54173960 Steel Gtr RX
    27|5 Production E Gtr|41739 E.Gtr Ch/Dly DNC
    33|5 HBass Fing&Pick1
    56|5417 JazzTrumpet5 DNC
    61|54173960 Trumpet Ens1 Y+
    81|5 Spring Lead EDM
    @121.36
    4|541739 Wurly Logic
    16|541739 Organ 16+51/3 V.
    19|54 Larigot
    25|5 Steel Guitar5 DNC|41739 ClassicSteel DNC
    27|54179 Clean Funk RX2|3 Clean Funk RX1
    33|5 HBass Fing&Pick2
    56|54 Jazz Cornet DN2
    61|54173960 Trumpet Ens2 Y+
    81|5 Big Noise Lead
    @121.37
    4|5 Wurly Clean 2|41739 Reed EP Clean
    16|5417 BX3 Gospel
    19|5 Plenum Vacui
    25|541739 Classic12Str Pro
    27|541739 E.Gtr Amp DNC
    56|5 Flugelhorn 1 DN2|4 Real Flugel DN2
    61|54179 MorphAttackBrass
    81|5 Wide Pulse
    @121.38
    4|541739 Wurly Amp
    16|5 Gospel Organ|417 Gospel Organ 1
    19|5 Synth Drone
    25|541739 Classic12Str DNC
    27|5417 Strat N Cln DNC
    56|5 Trumpet 1 DN2
    61|541 Horns Swell1 DNC
    81|5 Narrow Pulse
    @121.39
    4|5 Wurly Tremolo 1|417 Tremolo Wurly 1|39 Wurly Clean 1
    16|5 Lower Organ 1|417 Organ Low 1
    25|5417 Classic12Strings|39 Classic 12Str RX
    27|54 Strat N DI DNC
    56|5 Trumpet 2 DN1
    61|54 Horns Swell2 DNC|1 Horns Sweel2 DNC
    81|5 Reverse Saw
    @121.40
    4|5417 Wurly Amp/Comp|39 Wurly AmpChorus
    16|5417 60’s Organ
    25|541739 Mandolin DNC
    27|541 Tele M Cln DNC
    56|5 Trumpet 3 DN2
    61|54 Swing Horns DNC
    81|5 PWM Lead 1
    @121.41
    4|5 Wurly Clean 1|417 Wurly Clean|39 Wurly Clean 2
    25|541739 Mandolin Orch.1
    27|54 Tele M DI DNC
    56|5 MexicoTrumpet1DN2
    61|54 Ballade Brass
    81|5 PWM Lead 2
    @121.42
    4|5417 Wurly Noise|39 Wurly RX Noise
    25|541739 Mandolin Orch.2
    27|54 LesP M Cln DNC
    56|5 MexicoTrumpet2DN2
    61|54 Trumpets DNC
    81|5 Trance Unison
    @121.43
    4|5 Tine EP Dry|41739 Natural EP
    25|5417 Mandolin UpDw|39 Mandolin
    27|54 LesP M DI DNC
    61|5 Trumpets Har Mute|4 TrumpetsHar Mute
    81|5 Rude Saw EDM
    @121.44
    4|5 Wurly Dry 2|41739 Natural Wurly
    25|54179 Steel Gtr DNC
    27|541 33X B DI DNC
    61|5 Trumpets Cup Mute|4 TrumpetsCup Mute
    81|5 Future Saw Pulse
    @121.45
    4|5 Tine EP Classic 1|417 Classic Tine EP
    25|5 Viola Caipira DNC|4 ViolaCaipira DNC
    27|541 Strat B DI DNC
    61|54 Horns Swell3 DNC|1 Horns Swell2 DNC|7 Horns Swell DNC
    81|5 Rude Octaver Y-
    @121.46
    4|5 MK I Stage|4 Pure Stage EP
    25|54 Bandolim
    81|5 Linked Saw Lead
    @121.47
    4|5 MK I Suitcase|4 Pure Suitcase EP
    25|5 Steel Guitar1 DNC|4 NaturalSteel DNC
    81|5 Double Synth
    @121.48
    4|5 Wurly Dry 1|4 Pure Wurly
    25|5 Steel Guitar2 DNC|4 Acous.Steel1 DNC
    81|5 MB Triangle RM
    @121.49
    4|5 MK II Stage
    25|5 Steel Guitar3 DNC|4 Acous.Steel2 DNC
    81|5 MB Saw RM
    @121.50
    4|5 MK II Suitcase
    25|5 Dobro DNC|4 Real Dobro DNC
    81|5 2 Saws Mono RM
    @121.51
    4|5 MK V Stage
    25|5 Steel Guitar4 DNC|41 CA Steel Gtr DNC
    81|5 Arp2600 PWM 1&2
    @121.52
    4|5 MK V Bright
    25|5 Mandolin UpDw Y-
    81|5 PWM 1&2 + Saw
    @121.53
    4|5 MK I Dyno
    81|5 Massive Unison
    @121.54
    4|5 MK II Stage Dry
    81|5 Saw Synth RD
    @121.55
    4|5 MK II SuitcaseDry
    81|5 Jump
    @121.56
    4|5 Wurly Line Out
    81|5 Arp Summer
    @121.57
    4|5 Wurly Mics
    81|5 Arp Banks
    @121.58
    4|5 Wurly Mic R
    81|5 Mini Shine
    @121.59
    4|5 Wurly Mic L
    81|5 Huge Analog
    @121.60
    4|5 Wurly Line Dry
    81|5 Mini 3Saw
    @121.61
    4|5 Wurly Mics Dry
    81|5 Mini Saw Aragon
    @121.62
    4|5 MK II Line RX
    81|5 Mini Beginning
    @121.63
    4|5 MK II Mic RX
    81|5 Mini Lucky
    @121.127
    16|54179 DRAWBARS|3 Digit.DRAWBARS
    @127.0
    0|54173960 Standard Kit1 XG
    1|5417 Standard Kit2 XG
    8|54173960 Room Kit XG
    9|3960 Standard Kit2 XG
    16|54173960 Rock Kit XG
    17|3960 Classic Kit XG
    24|54173960 Electro Kit XG
    25|54173960 Analog Kit XG
    32|54173960 Jazz Kit 1 XG
    33|5417 Jazz Kit 2 XG
    40|54173960 Brush Kit XG
    48|5417 Classic Kit XG|3960 Jazz Kit 2 XG
    """
}
