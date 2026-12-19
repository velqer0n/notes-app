"""Writes bleach/tiers.json: my tier lists for the Thousand-Year Blood War.

Each list is lines "TIER id=why; id=why". Ids are characters, techniques
or battles of the pack; the builder fails on an unknown one.
"""
import json
from pathlib import Path

D = Path(__file__).parent / 'bleach'
T = []


def tier(id, title, category, text, body):
    rows = {}
    for line in body.strip().splitlines():
        name, rest = line.strip().split(' ', 1)
        rows[name] = [[y.strip() for y in x.split('=', 1)]
                      for x in rest.split(';') if x.strip()]
    T.append(dict(id=id, title=title, category=category, text=text,
                  rows=rows))


P = 'Персонажи'
TE = 'Техники'
EV = 'Бои'

tier('power', 'Сила — все', P, 'Кто кого сильнее к концу войны.', '''
S+ yhwach=Всемогущий и сила Короля Душ; ichigo=финальный Гэцуга разрубил Яхве; aizen=бессмертен, Кёка Суйгэцу обманул даже Яхве
S zaraki=банкай, режет «Чудо» и метеорит; ichibe=держал Яхве, урезал силу вдвое; yamamoto=Дзанка но Тачи сжигает всё; kyoraku=банкай-трагедия и Кагэ-они; gerard=растёт от каждой раны; lille=«посланник Бога»
A urahara=переиграл Аскина; byakuya=три штернриттера разом; hitsugaya=взрослый банкай; mayuri=разобрал Перниду и зомби; haschwalth=Баланс; uryu=Антитезис; askin=смертельная доза; senjumaru=станок шести мотков; unohana=первый Кенпачи; pernida=рука Короля Душ
B rukia=абсолютный ноль; renji=Сōō Забимару; soifon; kensei; rose; hirako; yoruichi; grimmjow; bazzb; asnodt; mask; gremmy; bambietta; candice; giselle; liltotto; nanao=Хаккёкэн против божьей силы
C ikkaku; yumichika; iba; hisagi; rangiku; isane; meninas; nianzol; robert; cangdu; bg9; driscoll; quilge; pepe; nanana; jerome; berenice; royd; loyd
D omaeda; kira; hinamori; ganju; kon; ebern
''')

tier('power_shinigami', 'Сила — шинигами', P, '', '''
S+ ichigo=все три крови; aizen
S yamamoto; ichibe; zaraki; kyoraku; unohana
A urahara; byakuya; hitsugaya; mayuri; senjumaru; yoruichi
B rukia; renji; soifon; kensei; rose; hirako; komamura; oetsu; kirio; tenjiro; isshin; nanao
C ikkaku; iba; hisagi; rangiku; isane; nemu; yachiru; lisa; love; hiyori; mashiro; yumichika
D omaeda; kira; hinamori; sasakibe=погиб в первой серии; hanataro
''')

tier('power_quincy', 'Сила — квинси', P, '', '''
S+ yhwach
S gerard; lille; uryu=Антитезис и стрела Рюкена
A haschwalth; askin; pernida; bazzb
B asnodt; mask; gremmy; bambietta; candice; giselle; liltotto; masaki
C quilge; meninas; nianzol; robert; cangdu; bg9; driscoll; pepe; nanana; ryuken
D jerome; berenice; royd; loyd; katagiri
''')

tier('power_sternritter', 'Сила — штернриттеры', P, 'Без Яхве.', '''
S gerard=«M» — Чудо; lille=«X» — Ось; pernida=«C»
A haschwalth=«B» — Баланс; askin=«D» — смертельная доза; uryu=«A» — Антитезис; bazzb=«H» — Жар
B asnodt=«F» — Страх; mask=«S» — Звезда; gremmy=«V» — Воображение; bambietta=«E» — Взрыв; candice=«T» — Гром; giselle=«Z» — Зомби; liltotto=«G» — Обжора
C quilge=«J» — Тюрьма; meninas=«P» — Сила; nianzol=«W» — Ветер; robert=«N»; cangdu=«I» — Железо; bg9=«K»; driscoll=«O» — Превышение; pepe=«L» — Любовь; nanana=«U» — Неизвестное
D jerome=«R» — Рёв; berenice=«Q» — Вопрос; royd=«Y» — Ты сам; loyd=«Y»
''')

tier('power_arrancar', 'Сила — арранкары', P, '', '''
S harribel=королева Уэко Мундо
A grimmjow=добил Квилге; nel=Ланзадор Верде
B apacci; milarose; sungsun; ayon=химера Трес Бестиас; dordoni; cirucci
C loly; menoly; luppi; charlotte; pesche; dondochakka; ebern
''')

tier('power_captains', 'Сила — капитаны', P, 'Капитаны Готэй 13 во время войны.', '''
S+ yamamoto
S zaraki; kyoraku; unohana
A byakuya; hitsugaya; mayuri
B soifon; kensei; rose; hirako; komamura; ukitake
''')

tier('power_lieutenants', 'Сила — лейтенанты', P, 'Маширо — супер-лейтенант.', '''
S mashiro=супер-лейтенант, сильнее многих капитанов; rukia=банкай Хакка но Тогамэ; renji=банкай Сōō Забимару
A nanao=меч без лезвия Хаккёкэн; nemu=400 секунд против Перниды; yachiru=шикай Санпо Кенджу
B hisagi; rangiku; isane; iba
C omaeda; kira; hinamori; sasakibe; okikiba
''')

tier('power_zero', 'Сила — Нулевой отряд', P, '', '''
S ichibe=держал Яхве
A senjumaru=станок шести мотков
B oetsu=Сирафуси; kirio
C tenjiro=проиграл Аскину
''')

tier('power_fullbring', 'Сила — фулбрингеры', P, '', '''
S ginjo
A chad=La Muerte; tsukishima
B riruka; yukio
''')

tier('power_villains', 'Сила — злодеи', P, 'Враги Готэя в этой войне.', '''
S+ yhwach
S gerard; lille; aizen=в оковах, но на стороне Яхве не был
A haschwalth; askin; pernida
B asnodt; mask; gremmy; bambietta; candice; giselle; liltotto
C quilge; meninas; nianzol; robert; cangdu; bg9; driscoll; pepe; nanana
D jerome; berenice; royd; loyd; ebern
''')

tier('cheat', 'Уровень чита', P, 'Насколько способность ломает правила.', '''
S+ yhwach=видит и меняет будущее; aizen=бессмертие и иллюзия
S gremmy=всё, что вообразит; gerard=чем больнее, тем сильнее; ichibe=стирает имена и смысл; askin=смертельная доза чего угодно
A haschwalth=перекладывает несчастье; lille=пуля проходит сквозь всё; uryu=меняет местами раны; urahara=переписывает строение; mayuri=лекарства на всё; giselle=зомби из любого
B bazzb; asnodt; mask; candice; liltotto; pepe; nanana; senjumaru; unohana
''')

tier('beauty_f', 'Красота — женщины', 'Красота', 'Моё мнение. Без Жизель.', '''
S+ orihime=Орихимэ — вне конкуренции
S yoruichi; rangiku; harribel; nel; rukia; masaki
A unohana; senjumaru; nanao; soifon; candice; bambietta; isane; lisa
B meninas; liltotto; hinamori; kirio; nemu; mashiro; riruka; tatsuki; cirucci
C hiyori; yachiru; kukaku; apacci; milarose; sungsun; loly; menoly; katagiri
''')

tier('beauty_m', 'Красота — мужчины', 'Красота', 'Моё мнение. Без Юсиро.', '''
S byakuya; aizen; ichigo; hitsugaya; kyoraku; uryu
A haschwalth; urahara; grimmjow; hirako; ukitake; gin; renji; hisagi
B bazzb; isshin; rose; kensei; askin; yhwach; ginjo; tsukishima
C zaraki; ikkaku; yumichika; mayuri; oetsu; ichibe; iba; love
D mask; driscoll; pepe; omaeda; gerard; nianzol
''')

tier('shikai', 'Шикаи', TE, 'Что сильнее и интереснее.', '''
S ryujin=Рюдзин Дзякка; kyoka_suigetsu; katen=детские игры насмерть; ichimonji=чёрные чернила стирают
A senbon; hyorinmaru; sode_no_shirayuki=настоящий — её тело; ashisogi_jizo; nozarashi; zangetsu_true
B zabimaru; suzumebachi; sakanade; haineko; sogyo; minazuki_s; kazeshini; engetsu; zangetsu
C gonryomaru; sanpo_kenju; hyoketsu
''')

tier('bankai', 'Банкаи', TE, '', '''
S+ zanka=Дзанка но Тачи; shirafude_ichimonji
S kyoraku_bankai; kenpachi_bankai; hakka_no_togame=абсолютный ноль; shigaraminotsuji; daiguren=взрослая форма; ichigo_true_bankai
A kageyoshi; senkei; mayuri_bankai; minazuki_b; tensa; soo_zabimaru; kokujo; tekken_tachikaze; kinshara; sakashima
B tenken; jakuho; koko; hakuteiken
''')

tier('schrift', 'Шрифты', TE, '', '''
S+ almighty=«A» Яхве — Всемогущий
S the_miracle; antithesis; balance
A fear; heat; explode; love
B iron; jail; overkill; yourself
C roar; question
''')

tier('vollstandig', 'Фолльштендиги', TE, '', '''
S lille_vollstandig=посланник Бога; uryu_vollstandig
A hass_heine; tatar_foras
B vollstandig=Квилге
''')

tier('resurreccion', 'Ресуррексьоны', TE, '', '''
A cascada; lanzador_verde
''')

tier('fullbring', 'Фулбринги', TE, '', '''
S la_muerte
A brazo_izquierda
B brazo
''')

tier('kido', 'Кидо', TE, '', '''
S kurohitsugi=Курохицуги сквозь оковы; senri_tsutensho
A hakudan_keppeki
B tenteikura
''')

tier('fights', 'Бои — по моему мнению', EV, 'Насколько хорошим был бой: зрелище, напряжение, смысл.', '''
S+ ichibe_yhwach=имена, чернила, «разделись надвое»; e25=Кенпачи против Уноханы; ichigo_yhwach_final=финал войны
S e20=Ямамото против Яхве; rukia_asnodt=абсолютный ноль; kenpachi_gremmy=метеорит и Нозараши; senjumaru_schutzstaffel=станок; mayuri_pernida=жертва Нэму; kyoraku_lille; e19=Ямамото против Ройда
A mask_kensei_rose; senjumaru_uryu; bazzb_jugram; uryu_jugram; urahara_askin; hitsugaya_gerard; kenpachi_gerard; ichigo_yhwach_palace; e11=Кёраку против Аккутрона; e6=Кенпачи против трёх; e7=Ас Нодт крадёт банкай
B hitsugaya_bazzb; ichigo_femritter; ichigo_uryu; renji_uryu; aizen_mask; gotei_gerard; mayuri_hitsugaya; e5; e8; e9; e10; e13; e14; e17
C hirako_bambietta; mask_lieutenants; byakuya_three; oetsu_gerard; tenjiro_askin; yoruichi_askin; kenpachi_pernida; e15; e16; e12
D rose_nanana; yachiru_gremmy; byakuya_pepe; pepe_zombies; senjumaru_nianzol; kirio_lille; kirio_uryu; lille_zero; grimmjow_askin; ichigo_team_askin; senjumaru_gerard
''')

tier('epic', 'Эпичные моменты', EV, '', '''
S+ ichigo_yhwach_final; e20; ichibe_yhwach
S e25; rukia_asnodt; senjumaru_schutzstaffel; kenpachi_gremmy; mayuri_pernida
A hitsugaya_gerard; kenpachi_gerard; kyoraku_lille; mask_kensei_rose; senjumaru_uryu; bazzb_jugram; urahara_askin
''')

tier('sliv', 'Сливы', EV, 'Где персонажа слили сильнее, чем он заслуживал.', '''
S+ rose_nanana=Роуза убрали за кадром; mask_lieutenants=трое лейтенантов в ноль
S grimmjow_askin=Гриммджо снова ни с чем; tenjiro_askin; kirio_lille; oetsu_gerard
A byakuya_pepe; yachiru_gremmy; senjumaru_gerard; gotei_gerard
''')

(D / 'tiers.json').write_text(json.dumps(T, ensure_ascii=False, indent=1) + '\n')
print(len(T), 'lists')
