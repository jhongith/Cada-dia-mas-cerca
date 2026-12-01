# Nícol, cada día más cerca

La app de Nícol para prepararse al examen de ingreso a la Normal de Camiri (ESFM Pluriétnica del Oriente y Chaco), gestión 2027.

**App:** https://jhongith.github.io/Cada-dia-mas-cerca/

- Simulacro completo con la estructura de 2026: 100 preguntas en 120 minutos (comprensión lectora 30, razonamiento lógico 30, conocimientos generales 20, habilidades socioemocionales 20).
- Mini simulacro, práctica por ámbito, reto de 3 vidas y repaso de errores, con el sustento de cada respuesta.
- **El camino de Nícol:** cada día que cumple la meta de 20 preguntas, su personaje avanza un paso; son 40 pasos (Puente del Parapetí, Mitad del camino, Mirador de la serranía) hasta la ESFM Camiri.
- Ejercicios de razonamiento que se generan solos, rachas diarias, niveles, sonidos y confeti.
- **Mensajes de ánimo:** en cada parada del camino (pasos 10, 20, 30 y 40) se abre una carta motivadora; los sobres quedan en el camino para releerlos. Los textos están en `LETTERS`, dentro de `index.html`, y se pueden personalizar.
- **Recordatorio diario:** agrega a Google Calendar (o como archivo .ics en iPhone) un aviso diario a la hora que ella elija, hasta el 15 de febrero.
- **Compartir mi avance:** arma un mensaje de WhatsApp con su paso, racha, nivel, meta del día y aciertos por ámbito.
- **Premios con vales:** cada nivel nuevo (del 2 al 11) y la llegada a la ESFM dan un vale con código QR. Quien entrega el premio puede escanear el QR para verificarlo y confirma el canje con su PIN. Los premios se cambian en «Ver todos los premios» › «Configurar premios».
- **Música de fondo:** suave, generada por la app (sin archivos de audio); se prende o apaga con el botón de la nota musical y se pausa al salir de la app.
- 60 preguntas de habilidades socioemocionales (antes 30).
- El nombre se puede cambiar con «Cambiar nombre», al pie de la pantalla de inicio.
- Se instala como app en el celular y funciona sin internet después de abrirla una vez.

## Instalar en el celular

- **Android (Chrome):** abre el enlace y toca «Instalar», o el menú ⋮ y luego «Instalar app». El ícono se llama «Nícol avanza».
- **iPhone (Safari):** botón Compartir y luego «Agregar a inicio».

## Editar preguntas

Las preguntas están en `preguntas.json` (una por línea) y los textos de lectura en `textos.json`. En cada pregunta, `o` son las opciones, `c` es el índice de la correcta y `e` es el sustento.

Las preguntas son de práctica, elaboradas con la estructura del repositorio oficial 2026 del Ministerio de Educación; no son las preguntas oficiales.

Incluye qrcode-generator (c) 2009 Kazuhiko Arase, licencia MIT.
